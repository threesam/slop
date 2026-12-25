#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
for test in christmas trail sky stream snow sizzle; do
  ./build/slop "--$test-selftest"
done
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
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
