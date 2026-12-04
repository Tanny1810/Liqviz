# Building the MediaRemote adapter

The framework is built from [ungive/mediaremote-adapter commit 9e9dcbe4f05e322a35e818c256b3e960c3a74f28](https://github.com/ungive/mediaremote-adapter/tree/9e9dcbe4f05e322a35e818c256b3e960c3a74f28),
dated November 27, 2026, under its existing BSD 3-Clause license, plus Liqviz's local
`liqviz-up-next.m` queue extension (covered by this repository's GPL-3.0 license).

This revision includes `supportedCommands` in the existing `get` response. Apple Music reports its live
shuffle/repeat values in those command options rather than the top-level Now Playing fields. Liqviz reads
them during its existing one-second poll, with the same runtime processes and permissions.

Both the Xcode and command-line app builds compile the universal arm64/x86_64 adapter from source.
The build downloads the pinned source archive from GitHub, checks its SHA-256, and caches it under
`build/`. To build just the framework using Apple's Command Line Tools:

```sh
scripts/build-media-adapter.sh
```

This puts an ad hoc signed framework in `build/MediaRemoteAdapter.framework`. The app build signs the
framework with the app's identity and places it directly in the bundle.

The deployment target is macOS 26, matching Liqviz. The existing Perl wrapper remains compatible with this
framework's environment entry points. The wrapper also exposes the optional `get_queue` entry point.

`get_queue` adds `upNext` to the normal snapshot. It requests at most three queue items and 64 px thumbnails,
then verifies the current item's identifier and owning process before returning the next item. If a track
advances during the request it refreshes the snapshot once. Missing APIs, timeouts, and players that expose
no next item degrade to ordinary playback controls. Original `get`, `stream`, and transport calls are unchanged.
Only the Up next setting requests queue data; there is no queue lookup on the drawing clock.
