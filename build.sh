#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p build
MACOSX_DEPLOYMENT_TARGET=14.0 swiftc -O -j 5 src/*.swift -o build/slop -framework AppKit -framework QuartzCore -framework Metal
