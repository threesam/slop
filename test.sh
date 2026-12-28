#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
for test in christmas trail sky stream snow sizzle library; do
  ./build/slop "--$test-selftest"
done
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Replay a shelf impact that splits a book into its covers and loose pages.
export PIXEL_SEED=17543
./build/slop --library --raw 320 180 24 2 33.25 12 > "$tmp/fall.bgra"
test "$(wc -c < "$tmp/fall.bgra")" -eq $((320 * 180 * 4 * 2))
dd if="$tmp/fall.bgra" of="$tmp/first" bs=$((320 * 180 * 4)) count=1 2>/dev/null
dd if="$tmp/fall.bgra" of="$tmp/next" bs=$((320 * 180 * 4)) skip=1 2>/dev/null
./build/slop --library --raw 320 180 24 1 33.25 12 > "$tmp/replay"
cmp "$tmp/first" "$tmp/replay"
./build/slop --library --frame "$tmp/reader.png" 7 12 360x640
./build/slop --library-cover --frame "$tmp/cover.png" 7 12 360x640
if cmp -s "$tmp/first" "$tmp/next" || cmp -s "$tmp/reader.png" "$tmp/cover.png"; then
  echo "Library motion or viewpoint did not change" >&2
  exit 1
fi
if ./build/slop --library --classic --frame "$tmp/bad.png" 7 12 320x180 2>/dev/null; then
  echo "Conflicting scene flags accepted" >&2
  exit 1
fi
echo "Library replay, motion, viewpoints and scene options passed"
export PIXEL_SEED=21
./build/slop --fireside-portrait --frame "$tmp/talk.png" 7 17 640x360
./build/slop --fireside-portrait --frame "$tmp/reply.png" 10 17 640x360
./build/slop --frame "$tmp/elf.png" 7 17 640x360
./build/slop --fireside --frame "$tmp/hosts.png" 7 17 640x360
if cmp -s "$tmp/talk.png" "$tmp/reply.png" || cmp -s "$tmp/elf.png" "$tmp/hosts.png"; then
  echo "Fireside frames did not change" >&2
  exit 1
fi
./build/slop --classic --raw 320 180 24 3 7 17 > "$tmp/frames.bgra"
test "$(wc -c < "$tmp/frames.bgra")" -eq $((320 * 180 * 4 * 3))
if ./build/slop --frame "$tmp/bad.png" 2 25 1920x1080 2>/dev/null; then
  echo "Invalid light hour accepted" >&2
  exit 1
fi
echo "Fireside, frame size and CLI checks passed"
