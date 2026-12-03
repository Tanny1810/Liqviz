//! liqviz-stems: live stem separation for Liqviz. Splits the music into drums, bass, vocals and other as it plays.
//!
//! Input:  liqviz-audio's stream, UDP 127.0.0.1:47801. float32; first value 3, then interleaved stereo at 44.1 kHz.
//! Model:  StemgenRT (streaming HS-TasNet, ONNX, 128-sample hops), github.com/sweetspotsoundsystem/HS-TasNet.
//!         Code MIT; weights CC BY-NC-SA 4.0. Checked against its SHA-256 before use.
//! Output: to Liqviz, UDP 127.0.0.1:47802, every 512 samples (~86 a second), float32:
//!           [2, level x4, hit x4, pan x4, wave 4x128, share x4], stems in the order drums, bass, vocals, other
//!   level  the stem's loudness in its band, 0..1 against its own recent peak (30 dB range); 0 when inaudible
//!   share  the stem's loudness in its band, 0..1 against the mix's recent peak (30 dB range), so a quiet layer
//!          stays small even when nothing else plays
//!   hit    0, or the size of a sudden rise (natural-log band energy rise over ~35 ms, 0.9 and up) when the stem
//!          starts a note, hit or syllable
//!   pan    where the stem sits, -1 left .. +1 right: on a hit, where the new sound appeared (the rise in each
//!          channel); otherwise where the stem's energy is
//!   wave   the stem's last ~23 ms as 128 points, -1..1 against its recent peak, shifted to best match the previous
//!          frame so it does not jitter (projectM's waveform alignment idea)
//! Hits: band energy rises by > 0.9 over 3 frames, at the rise's local maximum, while the stem is within 10 dB of the
//! mix in its band and audible (> -50 dB of the mix's peak); 60 ms apart.
//! Idle while no audio arrives (liqviz-audio sends nothing in silence); the model state resets after a 0.3 s gap.
//!
//! Usage: liqviz-stems <model.onnx>                            run live
//!        liqviz-stems <model.onnx> --dump <in.f32> <out.f32>  run on a file of interleaved 44.1 kHz stereo float32
//!                                                             and write every packet (for regression checks)

use std::f64::consts::PI;
use std::net::UdpSocket;
use std::sync::Arc;
use std::time::{Duration, Instant};

use ort::session::Session;
use ort::session::builder::{AutoDevicePolicy, GraphOptimizationLevel};
use ort::value::TensorRef;
use realfft::{RealFftPlanner, RealToComplex};
use sha2::{Digest, Sha256};

const MODEL_SHA256: &str = "0a49388dd2a47986ab9a161c8764c22853b4d601c188ac052eb530f076d513c7";
const SR: f64 = 44100.0;
const HOP: usize = 128;
const FRAME: usize = 512;
const NFFT: usize = 2048;
const BINS: usize = NFFT / 2 + 1;
const BANDS: [(f64, f64); 4] = [(30.0, 16000.0), (30.0, 250.0), (150.0, 5000.0), (150.0, 8000.0)];
const RISE: f64 = 0.9;
const REL_DB: f64 = -10.0;
const AUD_DB: f64 = -50.0;
const GAP: f64 = 0.06;
const LEVEL_RANGE_DB: f64 = 30.0;
const LEVEL_FALL_DB: f64 = 1.5 * FRAME as f64 / SR; // the stem's own peak falls 1.5 dB a second
const IN_PORT: u16 = 47801;
const OUT_PORT: u16 = 47802;
const PACKET: usize = 1 + 4 + 4 + 4 + 4 * 128 + 4;

type Res<T> = Result<T, Box<dyn std::error::Error>>;

// MARK: - Separator

/// The streaming model with its recurrent state. hop(2x128 planar) -> 4 stems x 2 channels x 128.
struct Separator {
    session: Session,
    /// Recurrent state inputs: name, shape, values. Each run's "next_<name>" output becomes the next input.
    states: Vec<(String, Vec<i64>, Vec<f32>)>,
}

impl Separator {
    fn new(path: &str) -> Res<Self> {
        let bytes = std::fs::read(path)?;
        let digest: String = Sha256::digest(&bytes).iter().map(|b| format!("{b:02x}")).collect();
        if digest != MODEL_SHA256 {
            return Err(format!("model checksum differs: {path}").into());
        }
        let env = ort::init().with_name("liqviz-stems").with_telemetry(false).build()?;
        // CPU only: ort's default device policy hands the model to CoreML on macOS, which cannot compile it
        // (and was slower when measured: 3.2 ms per 2.9 ms hop).
        let session = Session::builder(&env)?
            .with_auto_device(AutoDevicePolicy::PreferCPU)?
            .with_optimization_level(GraphOptimizationLevel::All)?
            .with_intra_threads(1)?
            .with_inter_threads(1)?
            .with_parallel_execution(false)?
            .with_intra_op_spinning(false)?
            .with_inter_op_spinning(false)?
            .commit_from_memory(&bytes)?;
        let mut states = Vec::new();
        for input in session.inputs() {
            if input.name() == "audio_chunk" {
                continue;
            }
            let shape: Vec<i64> = input.dtype().tensor_shape().ok_or("state input is not a tensor")?.iter().copied().collect();
            let n = shape.iter().product::<i64>() as usize;
            states.push((input.name().to_string(), shape, vec![0.0; n]));
        }
        Ok(Self { session, states })
    }

    fn reset(&mut self) {
        for s in &mut self.states {
            s.2.fill(0.0);
        }
    }

    /// x: planar [left 128, right 128]. Returns [stem][channel][sample] flattened (4*2*128).
    fn hop(&mut self, x: &[f32]) -> Res<Vec<f32>> {
        let mut inputs: Vec<(String, ort::session::SessionInputValue<'_>)> = Vec::with_capacity(self.states.len() + 1);
        inputs.push(("audio_chunk".into(), TensorRef::from_array_view((vec![1i64, 2, HOP as i64], x))?.into()));
        for (name, shape, data) in &self.states {
            inputs.push((name.clone(), TensorRef::from_array_view((shape.clone(), data.as_slice()))?.into()));
        }
        let out = self.session.run(inputs)?;
        let (_, y) = out["separated_chunk"].try_extract_tensor::<f32>()?;
        if !y.iter().all(|v| v.is_finite()) {
            drop(out);
            self.reset();
            return Ok(vec![0.0; 4 * 2 * HOP]);
        }
        let y = y.to_vec();
        let mut next = Vec::with_capacity(self.states.len());
        for (name, _, _) in &self.states {
            let (_, v) = out[format!("next_{name}").as_str()].try_extract_tensor::<f32>()?;
            next.push(v.to_vec());
        }
        drop(out);
        for (s, v) in self.states.iter_mut().zip(next) {
            s.2 = v;
        }
        Ok(y)
    }
}

// MARK: - Features

/// Per 512-sample frame: each stem's level, hit, pan, share and aligned waveform (see the notes at the top).
struct Features {
    win: Vec<f32>,
    masks: [Vec<bool>; 4],
    lag: Vec<f64>,
    fft: Arc<dyn RealToComplex<f32>>,
    scratch_in: Vec<f32>,
    scratch_out: Vec<realfft::num_complex::Complex<f32>>,
    /// 13 rows of NFFT: 4 stems mono, 4 left, 4 right, mix mono.
    buf: Vec<[f32; NFFT]>,
    lr: [[[f64; 2]; 4]; 4], // last 4 frames: stem band energy per channel
    hit_pan: [f64; 4],
    le: [[f64; 4]; 4],   // last 4 frames: log band energy
    rise: [[f64; 4]; 2], // two frames ago, one frame ago
    ok: [bool; 4],
    peak: f64,
    top_db: [f64; 4],
    last_hit: [f64; 4],
    wave: [[f32; 128]; 4],
    wave_peak: [f32; 4],
    n: u64,
}

struct FrameOut {
    levels: [f64; 4],
    hits: [f64; 4],
    pan: [f64; 4],
    share: [f64; 4],
}

impl Features {
    fn new() -> Self {
        // np.hanning: symmetric window.
        let win = (0..NFFT).map(|i| (0.5 - 0.5 * (2.0 * PI * i as f64 / (NFFT - 1) as f64).cos()) as f32).collect();
        let freqs: Vec<f64> = (0..BINS).map(|k| k as f64 * SR / NFFT as f64).collect();
        let masks = BANDS.map(|(lo, hi)| freqs.iter().map(|&f| f >= lo && f < hi).collect());
        let lag = (0..=1024).step_by(8).map(|k| 1.0 + 0.15 * (1024 - k) as f64 / 1024.0).collect();
        let fft = RealFftPlanner::<f32>::new().plan_fft_forward(NFFT);
        let scratch_in = fft.make_input_vec();
        let scratch_out = fft.make_output_vec();
        let mut f = Self {
            win, masks, lag, fft, scratch_in, scratch_out,
            buf: vec![[0.0; NFFT]; 13], lr: [[[1e-10; 2]; 4]; 4], hit_pan: [0.0; 4], le: [[(1e-10f64).ln(); 4]; 4],
            rise: [[0.0; 4]; 2], ok: [false; 4], peak: 1e-6, top_db: [-200.0; 4], last_hit: [-1.0; 4],
            wave: [[0.0; 128]; 4], wave_peak: [1e-4; 4], n: 0,
        };
        f.reset();
        f
    }

    fn reset(&mut self) {
        for row in &mut self.buf {
            row.fill(0.0);
        }
        self.lr = [[[1e-10; 2]; 4]; 4];
        self.hit_pan = [0.0; 4];
        self.le = [[(1e-10f64).ln(); 4]; 4];
        self.rise = [[0.0; 4]; 2];
        self.ok = [false; 4];
        self.peak = 1e-6;
        self.top_db = [-200.0; 4];
        self.last_hit = [-1.0; 4];
        self.wave = [[0.0; 128]; 4];
        self.wave_peak = [1e-4; 4];
        self.n = 0;
    }

    /// Power spectrum of one buffer row, summed over each band mask.
    fn band_energy(&mut self, row: usize) -> [f64; 4] {
        for i in 0..NFFT {
            self.scratch_in[i] = self.buf[row][i] * self.win[i];
        }
        self.fft.process(&mut self.scratch_in, &mut self.scratch_out).expect("fft");
        let mut e = [0.0f64; 4];
        for (b, mask) in self.masks.iter().enumerate() {
            e[b] = self.scratch_out.iter().zip(mask).filter(|(_, m)| **m).map(|(c, _)| c.norm_sqr() as f64).sum();
        }
        e
    }

    /// stems: [stem][channel][FRAME], mix: [channel][FRAME] (aligned).
    fn push(&mut self, stems: &[[[f32; FRAME]; 2]; 4], mix: &[[f32; FRAME]; 2]) -> FrameOut {
        for row in &mut self.buf {
            row.copy_within(FRAME.., 0);
        }
        let tail = NFFT - FRAME;
        for i in 0..4 {
            for t in 0..FRAME {
                let (l, r) = (stems[i][0][t], stems[i][1][t]);
                self.buf[i][tail + t] = (l + r) / 2.0;
                self.buf[4 + i][tail + t] = l;
                self.buf[8 + i][tail + t] = r;
            }
        }
        for t in 0..FRAME {
            self.buf[12][tail + t] = (mix[0][t] + mix[1][t]) / 2.0;
        }
        self.n += 1;

        let mut e = [0.0f64; 4];
        let mut lr = [[0.0f64; 2]; 4];
        for i in 0..4 {
            e[i] = self.band_energy(i)[i] + 1e-10;
            lr[i][0] = self.band_energy(4 + i)[i] + 1e-10;
            lr[i][1] = self.band_energy(8 + i)[i] + 1e-10;
        }
        let em = self.band_energy(12).map(|v| v + 1e-10);

        let mut rise_pan = [0.0; 4];
        let mut pan = [0.0; 4];
        for i in 0..4 {
            let g0 = (lr[i][0] - self.lr[0][i][0]).max(0.0);
            let g1 = (lr[i][1] - self.lr[0][i][1]).max(0.0);
            rise_pan[i] = (g1 - g0) / (g0 + g1 + 1e-10);
            pan[i] = (lr[i][1] - lr[i][0]) / (lr[i][0] + lr[i][1]);
        }
        self.lr.rotate_left(1);
        self.lr[3] = lr;
        self.peak = (self.peak * 0.9995).max(em[0]);
        let le = e.map(f64::ln);
        let mut rise = [0.0; 4];
        for i in 0..4 {
            rise[i] = le[i] - self.le[0][i];
        }
        self.le.rotate_left(1);
        self.le[3] = le;
        let mut ok = [false; 4];
        for i in 0..4 {
            ok[i] = 10.0 * (e[i] / em[i]).log10() > REL_DB && 10.0 * (e[i] / self.peak).log10() > AUD_DB;
        }

        // The previous frame is a hit if its rise is big, a local maximum, and the stem really is there.
        let t_prev = (self.n as f64 - 1.0) * FRAME as f64 / SR - (NFFT / 2) as f64 / SR;
        let (r1, r2) = (self.rise[1], self.rise[0]);
        let mut hits = [0.0; 4];
        for i in 0..4 {
            if r1[i] > RISE && r1[i] >= r2[i] && r1[i] >= rise[i] && self.ok[i] && t_prev - self.last_hit[i] > GAP {
                hits[i] = r1[i];
                self.last_hit[i] = t_prev;
                pan[i] = self.hit_pan[i];
            }
        }
        self.hit_pan = rise_pan;
        self.rise = [self.rise[1], rise];
        self.ok = ok;

        let mut levels = [0.0; 4];
        let mut share = [0.0; 4];
        let peak_db = 10.0 * self.peak.log10();
        for i in 0..4 {
            let db = 10.0 * e[i].log10();
            self.top_db[i] = (self.top_db[i] - LEVEL_FALL_DB).max(db);
            let lv = ((db - (self.top_db[i] - LEVEL_RANGE_DB)) / LEVEL_RANGE_DB).clamp(0.0, 1.0);
            levels[i] = if ok[i] { lv } else { 0.0 };
            share[i] = ((db - peak_db + LEVEL_RANGE_DB) / LEVEL_RANGE_DB).clamp(0.0, 1.0);
        }

        // Aligned waveforms: of the 129 windows over the last 46 ms, the one closest to the previous frame.
        for i in 0..4 {
            let recent = self.buf[i][NFFT - 1024..].iter().fold(0.0f32, |m, v| m.max(v.abs()));
            self.wave_peak[i] = (self.wave_peak[i] * 0.995).max(recent + 1e-4);
            let (mut best, mut best_err) = (0usize, f64::INFINITY);
            for (w, k) in (0..=1024).step_by(8).enumerate() {
                let mut err = 0.0f64;
                for j in 0..128 {
                    err += (self.buf[i][k + 8 * j] / self.wave_peak[i] - self.wave[i][j]).abs() as f64;
                }
                err *= self.lag[w];
                if err < best_err {
                    best_err = err;
                    best = k;
                }
            }
            for j in 0..128 {
                self.wave[i][j] = self.buf[i][best + 8 * j] / self.wave_peak[i];
            }
        }
        FrameOut { levels, hits, pan, share }
    }
}

// MARK: - Stream

/// Hops in, frames out: separates each 128-sample hop and computes features every 4 hops.
struct Stream {
    sep: Separator,
    feat: Features,
    prev_in: Vec<f32>,
    acc_s: [[[f32; FRAME]; 2]; 4],
    acc_m: [[f32; FRAME]; 2],
    k: usize,
}

impl Stream {
    fn new(model: &str) -> Res<Self> {
        Ok(Self {
            sep: Separator::new(model)?, feat: Features::new(), prev_in: vec![0.0; 2 * HOP],
            acc_s: [[[0.0; FRAME]; 2]; 4], acc_m: [[0.0; FRAME]; 2], k: 0,
        })
    }

    fn reset(&mut self) {
        self.sep.reset();
        self.feat.reset();
        self.prev_in.fill(0.0);
        self.k = 0;
    }

    /// x: planar [left 128, right 128]. Returns a packet every 4 hops.
    fn hop(&mut self, x: &[f32]) -> Res<Option<Vec<f32>>> {
        let y = self.sep.hop(x)?;
        let off = self.k * HOP;
        for s in 0..4 {
            for c in 0..2 {
                self.acc_s[s][c][off..off + HOP].copy_from_slice(&y[(s * 2 + c) * HOP..(s * 2 + c + 1) * HOP]);
            }
        }
        // The model's output lags its input by one hop.
        for c in 0..2 {
            self.acc_m[c][off..off + HOP].copy_from_slice(&self.prev_in[c * HOP..(c + 1) * HOP]);
        }
        self.prev_in.copy_from_slice(x);
        self.k += 1;
        if self.k < FRAME / HOP {
            return Ok(None);
        }
        self.k = 0;
        let o = self.feat.push(&self.acc_s, &self.acc_m);
        Ok(Some(packet(&o.levels, &o.hits, &o.pan, &self.feat.wave, &o.share)))
    }
}

fn packet(levels: &[f64; 4], hits: &[f64; 4], pan: &[f64; 4], waves: &[[f32; 128]; 4], share: &[f64; 4]) -> Vec<f32> {
    let mut p = Vec::with_capacity(PACKET);
    p.push(2.0);
    p.extend(levels.iter().map(|&v| v as f32));
    p.extend(hits.iter().map(|&v| v as f32));
    p.extend(pan.iter().map(|&v| v as f32));
    for w in waves {
        p.extend_from_slice(w);
    }
    p.extend(share.iter().map(|&v| v as f32));
    p
}

fn bytes(p: &[f32]) -> Vec<u8> {
    p.iter().flat_map(|v| v.to_le_bytes()).collect()
}

// MARK: - Modes

fn live(model: &str) -> Res<()> {
    let mut st = Stream::new(model)?;
    let rx = UdpSocket::bind(("127.0.0.1", IN_PORT))?;
    let tx = UdpSocket::bind(("127.0.0.1", 0))?;
    let dest = ("127.0.0.1", OUT_PORT);
    let mut pending: [Vec<f32>; 2] = [Vec::new(), Vec::new()];
    let mut active = false;
    let mut data = vec![0u8; 65536];
    let mut hop = vec![0.0f32; 2 * HOP];
    println!("listening on {IN_PORT}, sending to {OUT_PORT}");
    loop {
        let n = match rx.recv(&mut data) {
            Ok(n) => n,
            Err(e) if matches!(e.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut) => {
                // Audio stopped: idle until it returns.
                st.reset();
                pending[0].clear();
                pending[1].clear();
                let z = [0.0f64; 4];
                tx.send_to(&bytes(&packet(&z, &z, &z, &[[0.0; 128]; 4], &z)), dest)?;
                rx.set_read_timeout(None)?;
                active = false;
                continue;
            }
            Err(e) => return Err(e.into()),
        };
        if !active {
            rx.set_read_timeout(Some(Duration::from_millis(300)))?;
            active = true;
        }
        let a: Vec<f32> = data[..n].chunks_exact(4).map(|b| f32::from_le_bytes([b[0], b[1], b[2], b[3]])).collect();
        if a.len() < 3 || a[0] != 3.0 {
            continue;
        }
        for frame in a[1..].chunks_exact(2) {
            pending[0].push(frame[0]);
            pending[1].push(frame[1]);
        }
        if pending[0].len() > 8192 {
            // Fell behind: drop the backlog, stay current.
            for ch in &mut pending {
                let cut = ch.len() - 1024;
                ch.drain(..cut);
            }
        }
        let mut used = 0;
        while pending[0].len() - used >= HOP {
            hop[..HOP].copy_from_slice(&pending[0][used..used + HOP]);
            hop[HOP..].copy_from_slice(&pending[1][used..used + HOP]);
            used += HOP;
            if let Some(p) = st.hop(&hop)? {
                tx.send_to(&bytes(&p), dest)?;
            }
        }
        for ch in &mut pending {
            ch.drain(..used);
        }
    }
}

/// Runs a file through the same code and writes every packet; prints CPU seconds per second of audio.
fn dump(model: &str, input: &str, output: &str) -> Res<()> {
    let raw = std::fs::read(input)?;
    let x: Vec<f32> = raw.chunks_exact(4).map(|b| f32::from_le_bytes([b[0], b[1], b[2], b[3]])).collect();
    let frames = x.len() / 2;
    let mut st = Stream::new(model)?;
    let mut out = Vec::new();
    let mut hop = vec![0.0f32; 2 * HOP];
    let t0 = Instant::now();
    let cpu0 = cpu_seconds();
    let mut off = 0;
    while off + HOP < frames {
        for t in 0..HOP {
            hop[t] = x[2 * (off + t)];
            hop[HOP + t] = x[2 * (off + t) + 1];
        }
        if let Some(p) = st.hop(&hop)? {
            out.extend(bytes(&p));
        }
        off += HOP;
    }
    let cpu = cpu_seconds() - cpu0;
    std::fs::write(output, out)?;
    let secs = frames as f64 / SR;
    println!("{:.1} s of audio, cpu {:.2} s ({:.0}% of a core), wall {:.2} s", secs, cpu, cpu / secs * 100.0, t0.elapsed().as_secs_f64());
    Ok(())
}

/// User + system CPU seconds of this process (getrusage).
fn cpu_seconds() -> f64 {
    #[repr(C)]
    struct TimeVal {
        sec: i64,
        usec: i32,
    }
    #[repr(C)]
    struct RUsage {
        utime: TimeVal,
        stime: TimeVal,
        rest: [i64; 14],
    }
    unsafe extern "C" {
        fn getrusage(who: i32, usage: *mut RUsage) -> i32;
    }
    let mut ru = std::mem::MaybeUninit::<RUsage>::zeroed();
    // SAFETY: getrusage(RUSAGE_SELF = 0) fills the whole struct, which matches Darwin's layout.
    let ru = unsafe {
        getrusage(0, ru.as_mut_ptr());
        ru.assume_init()
    };
    ru.utime.sec as f64 + ru.utime.usec as f64 * 1e-6 + ru.stime.sec as f64 + ru.stime.usec as f64 * 1e-6
}

unsafe extern "C" {
    fn getppid() -> i32;
}

/// Started by Liqviz: exit once Liqviz is gone (the parent changes when it quits or crashes).
fn exit_with_parent() {
    // SAFETY: getppid has no preconditions.
    let parent = unsafe { getppid() };
    std::thread::spawn(move || loop {
        std::thread::sleep(Duration::from_secs(1));
        if unsafe { getppid() } != parent {
            std::process::exit(0);
        }
    });
}

fn main() {
    exit_with_parent();
    let args: Vec<String> = std::env::args().collect();
    let r = match args.as_slice() {
        [_, model] => live(model),
        [_, model, flag, input, output] if flag == "--dump" => dump(model, input, output),
        _ => {
            eprintln!("usage: liqviz-stems <model.onnx> [--dump <in.f32> <out.f32>]");
            std::process::exit(2);
        }
    };
    if let Err(e) = r {
        eprintln!("liqviz-stems: {e}");
        std::process::exit(1);
    }
}
