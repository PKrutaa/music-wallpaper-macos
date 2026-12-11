#!/bin/zsh
# Build the reviewed local sources. No external installer or binary downloads.
set -eu
cd "${0:A:h}"
exec ./build.sh --install
