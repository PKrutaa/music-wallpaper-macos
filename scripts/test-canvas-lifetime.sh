#!/bin/zsh
# Builds the isolated lifecycle check with the same command line tools as the app.
set -eu
cd "$(dirname "$0")/.."
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
swiftc Sources/Coverlock/{NativeArt,NowPlaying,Script,MotionArtwork,SpotifyCanvas,MotionURL}.swift \
  Tests/CanvasLifetime.swift -o "$stage/check"
"$stage/check"
