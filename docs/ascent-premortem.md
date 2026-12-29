# Ascent pre-mortem

Imagine the run looks good for a minute, then the viewer loses the stairs, sees the runner pass through steel, or starts predicting every jump. These are the checks to repeat when changing a route or a shot.

## Implementation

**The landing is inside a building.** A switchback can return under a tower from the next district. Reserve both branches and the turning bridge's full sweep before placing towers. Watch seed 0 around 205 seconds. The stairs should stay visible through the turn.

**A limb or the camera passes through steel.** Put the wheel rims beyond the ends of the spiral. Anchor snapped reinforcing rods to the underside of each broken tread in its own gravity frame. Check seed 149 at 204.84 seconds and seed 4 at 206.5 seconds. The camera clearance test samples 7,200 positions across six seeds. It checks a 9 cm margin against box geometry. It can miss contact between samples. The runner follows authored arcs and joint targets, so changes to stride or tread spacing still need a check for boots clipping rails.

**A restart changes the next move.** Keep all route choices keyed by seed and section. The replay test jumps from a cold start to an inversion and compares it with a late join. Preserve the seed and elapsed time when reporting a glitch.

**The frames arrive unevenly.** Check actual presentation intervals at native resolution, including long gaps and skips. A fast still render cannot establish sustained pacing. A missing timing response leaves an unmeasured interval.

## Cinematics

**A roll looks like a camera spin.** Watch seed 42 from 2.85 to 4.21 seconds and seed 21 from 9.33 to 10.59 in both views. Check that the glove stays put as the body goes past it. The shoulder should touch down before the back and the hood should clear the deck. In first person the steel passes overhead and the next flight comes back into view as the runner stands. The clearance test samples these rolls at 60 Hz. If you change the rounded mesh in `solidVertex`, keep its latitude rings in sync with `lowestRing` in the chase pose.

**The vault feels like a camera snap.** Let the runner spot the timber before planting a palm and look through the landing as the hand releases. Check seed 21 around 1.91 seconds, then watch the same move in chase view. The next flight should stay in frame. Comfort still needs a human viewing the sequence at full speed.

**Every obstacle feels the same.** Let the steep part of an inversion stand on its own. Keep two moves per quiet factory and allow one low rail on a straight approach. The route test counts runs of five identical moves across seeds and sections. Check the distribution after changing where each district starts.

Run `./test.sh` for route, motion, clearance and replay checks. See the [Ascent replay guide](../README.md#ascent) for frame and camera commands.
