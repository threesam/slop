# Ascent pre-mortem

Imagine the run looks good for a minute, then the viewer loses the stairs, sees the runner pass through steel, or starts predicting every jump. These are the checks to repeat when changing a route or a shot.

## Implementation

**The landing is inside a building.** A switchback can return under a tower from the next district. Reserve both branches and the turning bridge's full sweep before placing towers. Watch seed 21 from 2.35 to 3.7 seconds. The stairs should stay visible through the turn.

**A limb or the camera passes through steel.** Put the wheel rims beyond the ends of the spiral. Anchor snapped reinforcing rods to the underside of each broken tread in its own gravity frame. Check seed 21 at 153 seconds and seed 73 at 47 seconds. The camera clearance test samples 7,200 positions across six seeds. It checks a 9 cm margin against box geometry. It can miss contact between samples. The runner follows authored arcs and joint targets, so changes to stride or tread spacing still need a check for boots clipping rails.

**A restart changes the next move.** Keep all route choices keyed by seed and section. The replay test jumps from a cold start to an inversion and compares it with a late join. Preserve the seed and elapsed time when reporting a glitch.

**The frames arrive unevenly.** Check actual presentation intervals at native resolution, including long gaps and skips. A fast still render cannot establish sustained pacing. A missing timing response leaves an unmeasured interval.

## Cinematics

**A roll looks like a camera spin.** Watch seed 21 from 16.25 to 17.38 seconds and seed 73 from 15.52 to 16.63 in both views. Check that the glove stays put as the body goes past it. The shoulder should touch down before the back and the hood should clear the deck. In first person the steel passes overhead and the next flight comes back into view as the runner stands. The clearance test samples these rolls at 60 Hz. If you change the rounded mesh in `solidVertex`, keep its latitude rings in sync with `lowestRing` in the chase pose.

**The vault feels like a camera snap.** Let the runner spot the rail before planting a palm and look through the landing as the hand releases. Check seed 21 around 1.91 seconds, then watch the same move in chase view. The next flight should stay in frame. Across the first five minutes of the six seeds below, the fastest vault turn fell from about 253°/s to 144°/s, sampling the camera’s world direction at 60 Hz. Comfort still needs a human viewing the sequence at full speed.

**Every obstacle feels the same.** Let the steep part of an inversion stand on its own. Keep two moves per quiet factory and allow one low rail on a straight approach. Across sections 0 through 160 of seeds 0, 21, 42, 73, 149 and `UInt64.max`, that reduced streaks of five or more identical moves from 118 to 28. The longest streak was still eight leaps. Check the transitions between sections 89 and 90 of seed 149 before adding more jump variants.

Run `./test.sh` for route, motion, clearance and replay checks. See the [Ascent replay guide](../README.md#ascent) for frame and camera commands.
