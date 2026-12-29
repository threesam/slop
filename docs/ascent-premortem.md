# Ascent pre-mortem

Imagine the run looks good for a minute, then the viewer loses the stairs, sees the runner pass through steel, or starts predicting every jump. These are the checks to repeat when changing a route or a shot.

## Implementation

**The same block keeps coming back.** Compare the lot positions on both sides of the street across seeds and laps, ignoring colors and addresses. The route test checks 72 layouts, the space between lots during a hang and the gradual change on each side. Rejoin the run at 55.5 seconds with seed 21 and compare the storefronts with a cold start.

**The landing is inside a building.** A switchback can return under a tower from the next district. Reserve both branches and the turning bridge's full sweep before placing towers. Watch seed 0 around 205 seconds. The stairs should stay visible through the turn.

**A limb or the camera passes through steel.** Put the wheel rims beyond the ends of the spiral. Anchor snapped reinforcing rods to the underside of each broken tread in its own gravity frame. Check seed 149 at 204.84 seconds and seed 4 at 206.5 seconds. The camera clearance test samples 7,200 positions across six seeds. It checks a 9 cm margin against box geometry. It can miss contact between samples. The runner follows authored arcs and joint targets, so changes to stride or tread spacing still need a check for boots clipping rails.

**A restart changes the next move.** Keep all route choices keyed by seed and section. The replay test compares cold starts and late joins during an inversion, a roll, re-entry and the next landing. Preserve the seed and elapsed time when reporting a glitch.

**A later lap misses the clearing.** Resolve takeoff and landing from the seeded step clock. Check both sides of those boundaries on a fresh route and thousands of laps in. Flight speed must vary smoothly even when a sprint falls inside the descent. Check station and forest clearance at 60 Hz in both views for seeds 21 and 73.

**The frames arrive unevenly.** Check actual presentation intervals at native resolution, including long gaps and skips. A fast still render cannot establish sustained pacing. A missing timing response leaves an unmeasured interval.

**The canopy stalls the dive.** Check seed 21 around 289–291 seconds. Distant trees overlap across the whole frame. Resolve their coverage first and shade the sky once per visible pixel. Check the branch edges against the clouds as well as GPU time.

## Cinematics

**A catch feels weightless.** Follow seed 21 from 28.50 to 35.34 seconds in both views. The leading palm should catch first, the hips should settle below the ledge and the feet should press into its face. On the next bar, watch the hips swing past the fixed hands before release. The clearance test recovers wrist positions from the rendered gloves at 60 Hz.

**The corner looks like a camera pan.** Watch seed 17543 at 7.84–11.13 and 46.57–49.42 seconds in chase view. Count three alternating foot plants, a clear jump across the gap, then a brief two-hand grip across adjacent faces of the ledge. The hips should swing below the hands and the boots should land on the perpendicular stairs. In first person check that each glove stays put against the stripe until release and the exit comes into view before touchdown.

**The jump feels like a cut.** Watch seed 21 from 243 to 260 seconds in first person. The iris should open ahead and pass overhead. Earth stays in front as the runner pitches headfirst into the dive. Check the boots pass above the hood in chase view. After the dive, the trail visible between the pines at 291 seconds should stay in place through the landing. Check the body pitch and the flare in chase view.

**A roll looks like a camera spin.** Watch seed 42 from 2.85 to 4.21 seconds and seed 21 from 9.33 to 10.59 in both views. Check that the glove stays put as the body goes past it. The shoulder should touch down before the back and her head and tied hair should clear the deck. In first person the steel passes overhead and the next flight comes back into view as she stands. The clearance test samples these rolls at 60 Hz. If you change the rounded mesh in `solidVertex`, keep its latitude rings in sync with `lowestRing` in the chase pose.

**The vault feels like a camera snap.** Let the runner spot the timber before planting a palm and look through the landing as the hand releases. Check seed 21 around 1.91 seconds, then watch the same move in chase view. The next flight should stay in frame. Comfort still needs a human viewing the sequence at full speed.

**Every obstacle feels the same.** Let the steep part of an inversion stand on its own. Keep two moves per quiet factory and allow one low rail on a straight approach. The route test counts runs of five identical moves across seeds and sections. Check the distribution after changing where each district starts.

Run `./test.sh` for route, motion, clearance and replay checks. See the [Ascent replay guide](../README.md#ascent) for frame and camera commands.
