#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p build
# Only replace the previous executable after the link succeeds.
stage=$(mktemp -d build/.compile.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
MACOSX_DEPLOYMENT_TARGET=14.0 swiftc -O -j 5 src/*.swift -o "$stage/slop" -framework AppKit -framework QuartzCore -framework Metal
mv -f "$stage/slop" build/slop
