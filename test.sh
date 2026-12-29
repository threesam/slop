#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
for test in christmas trail sky stream snow sizzle library; do
  ./build/slop "--$test-selftest"
done
PIXEL_STAIRS_WORLD=galaxy PIXEL_STAIRS_MACHINE=silicon ./build/slop --worlds-selftest
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc src/Schedule.swift tests/ScheduleTests.swift -o "$tmp/schedule-tests"
"$tmp/schedule-tests"
swiftc src/AscentRoute.swift src/AscentCorner.swift src/AscentCut.swift src/AscentScenery.swift src/AscentPassage.swift tests/AscentRouteTests.swift -o "$tmp/ascent-route-tests"
"$tmp/ascent-route-tests"
swiftc src/AscentRoute.swift src/AscentCorner.swift src/AscentCut.swift src/AscentScenery.swift src/AscentPassage.swift src/AscentMotion.swift src/AscentStride.swift src/AscentDynamics.swift src/AscentJourney.swift src/AscentTransfer.swift src/AscentCornerMotion.swift src/AscentTraverse.swift tests/AscentMotionTests.swift -o "$tmp/ascent-tests"
"$tmp/ascent-tests"
swiftc -O -j 4 src/Ascent*.swift tests/AscentClearanceTests.swift -o "$tmp/ascent-clearance"
"$tmp/ascent-clearance"
./build/slop --check-schedule show.example.json
if ./build/slop --check-schedule /dev/null 2>/dev/null; then
  echo "Non-file schedule accepted" >&2
  exit 1
fi
if ./build/slop --raw 320 180 24 1 7 12 --schedule show.example.json > /dev/null 2>&1 ||
   ./build/slop --driven --driven --raw 320 180 24 0 7 now < /dev/null > /dev/null 2>&1; then
  echo "Misplaced schedule or duplicate director option accepted" >&2
  exit 1
fi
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
PIXEL_STAIRS_WORLD=water ./build/slop --worlds --frame "$tmp/ocean.png" 45 11 640x360
PIXEL_STAIRS_WORLD=machine ./build/slop --worlds --frame "$tmp/machine.png" 45 11 640x360
if cmp -s "$tmp/ocean.png" "$tmp/machine.png"; then
  echo "Three Worlds starting world did not change" >&2
  exit 1
fi
./build/slop --worlds --raw 320 180 24 3 45 11 > "$tmp/worlds.bgra"
test "$(wc -c < "$tmp/worlds.bgra")" -eq $((320 * 180 * 4 * 3))
# Replay one address in both viewpoints and confirm that the seed changes the built route.
./build/slop --ascent --raw 320 180 60 2 5.25 12 > "$tmp/ascent.bgra"
PIXEL_SEED=73 ./build/slop --ascent --raw 320 180 60 1 5.25 12 > "$tmp/other-route"
test "$(wc -c < "$tmp/ascent.bgra")" -eq $((320 * 180 * 4 * 2))
dd if="$tmp/ascent.bgra" of="$tmp/first" bs=$((320 * 180 * 4)) count=1 2>/dev/null
dd if="$tmp/ascent.bgra" of="$tmp/next" bs=$((320 * 180 * 4)) skip=1 2>/dev/null
./build/slop --ascent --raw 320 180 60 1 5.25 12 > "$tmp/replay"
cmp "$tmp/first" "$tmp/replay"
./build/slop --ascent-chase --raw 320 180 60 1 5.25 12 > "$tmp/chase"
cmp "$tmp/first" "$tmp/chase"
./build/slop --ascent-pov --raw 320 180 60 1 5.25 12 > "$tmp/pov"
test "$(wc -c < "$tmp/pov")" -eq $((320 * 180 * 4))
if cmp -s "$tmp/first" "$tmp/next" ||
   cmp -s "$tmp/first" "$tmp/other-route" ||
   cmp -s "$tmp/first" "$tmp/pov" ||
   ./build/slop --ascent --ascent-pov --frame "$tmp/bad.png" 0 12 320x180 2>/dev/null ||
   ./build/slop --ascent --ascent-chase --frame "$tmp/bad.png" 0 12 320x180 2>/dev/null ||
   ./build/slop --ascent --worlds --frame "$tmp/bad.png" 0 12 320x180 2>/dev/null; then
  echo "Ascent motion, viewpoint or scene selection failed" >&2
  exit 1
fi
# A live worker joining during an inversion must draw the very same frame
# as a cold seek, even after visiting another neighbourhood first.
printf '0 0\n12390 0\n' | PIXEL_SEED=4 ./build/slop --ascent --driven --raw 320 180 60 0 0 now > "$tmp/inversion"
tail -c $((320 * 180 * 4)) "$tmp/inversion" > "$tmp/joined"
PIXEL_SEED=4 ./build/slop --ascent --raw 320 180 60 1 206.5 12 > "$tmp/cold"
cmp "$tmp/cold" "$tmp/joined"
# Rejoin during a roll, a corner handoff, a swing, a mixed street, re-entry and the next landing.
for view in --ascent --ascent-pov; do
  printf '0 0\n600 0\n798 0\n2040 0\n3330 0\n16080 0\n17550 0\n' | PIXEL_SEED=21 ./build/slop "$view" --driven --raw 320 180 60 0 0 now > "$tmp/lap"
  # Driven frames include a line with their absolute index before the pixels.
  while read -r index seconds; do
    printf 'frame %s\n' "$index"
    PIXEL_SEED=21 ./build/slop "$view" --raw 320 180 60 1 "$seconds" 12
  done > "$tmp/cold" <<'FRAMES'
0 0
600 10
798 13.3
2040 34
3330 55.5
16080 268
17550 292.5
FRAMES
  cmp "$tmp/cold" "$tmp/lap"
done
echo "Ascent motion, seeds, replay, late joins, viewpoints and scene selection passed"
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
python3 tests/DirectorTests.py
python3 tests/LiveEdits.py
