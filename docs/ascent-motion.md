# Reading the run

Use seed `17543` and the default third-person camera. The times below are seconds from the start of the route. Watch at normal speed first. Then follow one boot through two landings.

## Where to look

| Seconds | What should be visible | Useful reference |
| --- | --- | --- |
| 26.45–30.38 | On a clear flight, the trailing heel folds up and both boots briefly clear the stairs. The opposite arm comes forward. Look for a shorter final step before the swing. | [Animation Mentor’s run cycle tutorial](https://www.animationmentor.com/blog/animating-dynamic-run-cycles/) explains how the airborne phase distinguishes a run from a walk. |
| 1.54 | Watch the outside shoe stay planted on the bank as the hips change direction. A last-second knee snap suggests the new foothold was chosen too late. | Ubisoft’s [Fitting the World](https://www.gdcvault.com/play/1023009/AI-Pathfinding-Techniques) describes anticipating terrain for foot placement in Assassin’s Creed. |
| 4.25–6.59 | The camera swings alongside the wall. One arm bears weight while the other reaches. The whole figure should remain visible as the boots push up. | [David Rosen’s procedural animation talk](https://www.youtube.com/watch?v=LNidsMesxSE) shows how to build fluid movement from a few key poses. |
| 7.84–11.13 | Follow the hips through three wall contacts, the jump, the catch and the turn. The runner should carry momentum across the gap until the hand takes her weight. | [Respawn’s Titanfall 2 tips](https://blog.playstation.com/?p=188803) emphasize using wall runs to keep advancing. [Insomniac’s Sunset Overdrive talk](https://www.gdcvault.com/play/1021789/Animation-Bootcamp-Locomotion-of-Sunset) covers fast traversal in third person. |
| 84.61–89.59 | The path narrows. Keep the same running rhythm across the beam and watch for a sliding foot where it widens again. | [Ubisoft’s motion matching article](https://www.ubisoft.com/en-us/studio/laforge/news/6xXL85Q3bF2vEj76xmnmIu/introducing-learned-motion-matching) explains why foot positions, velocities and the path ahead help maintain continuity. |

## How Ascent uses the route

[AscentStride.swift](../src/AscentStride.swift) looks ahead to the next safe foothold. Two long steps cover four treads, so the same foot still leads into a turn or jump. [AscentMotion.swift](../src/AscentMotion.swift) uses those contacts to position the hips, knees and boots. The poses are calculated from the route and time, with no recorded animation library. [AscentProfile.swift](../src/AscentProfile.swift) tracks the wall from the side on selected climbs.

For a visual reference, watch [Ubisoft’s comparison of parkour in Assassin’s Creed Unity and on a real course](https://www.youtube.com/watch?v=IAuDn3X-BpI). Then watch the order of the movement in Ascent. Her head turns toward the exit first, the shoulders follow, and the hips pivot over the bank. Before a climb she starts her reach on the last stride. Once her hand takes her weight, the fixed handhold controls the wrist.

The street jump at 56.15 seconds is a useful check on the legs. The foot that pushes off trails the other knee, then swings through to meet the landing tread. Watch the shoulder roll that follows the drop.

To inspect the climb and an open stride at the same resolution, run these from the repository root after building.

```sh
PIXEL_SEED=17543 ./build/slop --ascent --frame climb.png 5.42 12 1280x800
PIXEL_SEED=17543 ./build/slop --ascent --frame stride.png 28.4 12 1280x800
```

For the automated checks and their limits, see the [Ascent pre-mortem](ascent-premortem.md).
