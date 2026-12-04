#!/bin/sh
# Compiles Liqviz's pure-logic files with their plain-Swift tests and runs them.
set -e
cd "$(dirname "$0")/.."
out="${TMPDIR:-/tmp}/liqviz-tests"
swiftc -o "$out" Liqviz/App/KaraokeTimeline.swift Liqviz/App/OKLCH.swift Liqviz/App/PlaybackModes.swift Liqviz/App/UpNext.swift Liqviz/App/AdapterProcess.swift Liqviz/Shared/AudioSources.swift Liqviz/Tests/main.swift
"$out"
