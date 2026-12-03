# Third-party notices

Liqviz is free software under the GNU General Public License v3.0 (see `LICENSE`). It ships with, or talks to, the
works below. Each keeps its own licence; full texts are in `licenses/`.

## Shipped inside Liqviz.app

### StemgenRT v0.7 "independent" model weights
- Used by: `liqviz-stems`, the live stem separator (file `stemgenrt-independent.onnx`, unchanged).
- By: Axel Delafosse / StemgenRT, <https://github.com/sweetspotsoundsystem/StemgenRT-5.8>, building on Phil Wang's
  HS-TasNet implementation.
- Trained on MUSDB18-HQ (Z. Rafii et al., 2019, <https://zenodo.org/records/3338373>) and MoisesDB (I. Pereira,
  F. Araújo, F. Korzeniowski and R. Vogl, 2023, <https://arxiv.org/abs/2307.15913>).
- Licence: **CC BY-NC-SA 4.0** for the weights (`licenses/CC-BY-NC-SA-4.0.txt`), with the publisher's notice kept
  in `licenses/StemgenRT-WEIGHTS-LICENSE.md`. **Non-commercial:** Liqviz is free, and no copy of it that includes
  these weights may be sold. Share-alike applies to the weights and any changes to them.

### mediaremote-adapter
- Used by: the app, to read Now Playing and send play, pause, next and previous (`mediaremote-adapter.pl` and
  `MediaRemoteAdapter.framework`, unchanged).
- By: Jonas van den Berg and contributors, <https://github.com/ungive/mediaremote-adapter>.
- Licence: BSD 3-Clause (`licenses/mediaremote-adapter-BSD-3-Clause.txt`).

### ONNX Runtime and Rust crates
- Used by: `liqviz-stems`, linked in at build time through the `ort` crate.
- ONNX Runtime, © Microsoft Corporation, MIT licence, <https://github.com/microsoft/onnxruntime>.
- Rust crates (`ort`, `realfft`, `rustfft`, `sha2` and their dependencies): MIT and/or Apache-2.0 (one is ISC).
  `cargo metadata --manifest-path Liqviz/Separator/Cargo.toml` lists each one with its licence.

## Services Liqviz talks to (nothing is bundled)
- **LRCLIB** (<https://lrclib.net>): synced lyrics, looked up by song title, artist and length.
- **iTunes Search API** (Apple): cover art for songs that arrive without any (YouTube Music in Firefox), looked up
  by artist, album and title.

## Origin
Liqviz grew out of a personal fork of **Boring Notch** by TheBoredTeam (<https://github.com/TheBoredTeam/boring.notch>,
GPL-3.0), which is why Liqviz is GPL-3.0 too.
