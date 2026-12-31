# slop

Four procedural scenes for macOS. Each runs offline and in silence.

| Scene | Run after building |
| --- | --- |
| [Christmas Forest](#take-a-walk) | `./build/slop` |
| [Library Fall](#library-fall) | `./build/slop --library` |
| [Three Worlds](#three-worlds) | `./build/slop --worlds` |
| [Ascent](#ascent) | `./build/slop --ascent` |

The forest trail keeps growing as you follow it. Snow deepens up the mountain, deer step out of your way, and a bend in the path might lead to a frozen creek or a couple of bears fishing.

![An illuminated bridge over a frozen creek at sunset](docs/sunset.jpg)

## Take a walk

Use a Metal-capable Mac running macOS 14 or later with Xcode Command Line Tools installed. The Swift compiler builds the app directly. Metal compiles the shaders when the app starts.

```sh
git clone https://github.com/threesam/slop.git
cd slop
./build.sh
./build/slop
```

Use the green window button for full screen. Press **K** to shake snow off the branches, **S** to flicker the lights, **Space** to pause, or **Esc** to quit. The window targets 60 frames per second and scales its render surface up to 1920 × 1080. Performance depends on the GPU.

Every launch picks a fresh seed. Set `PIXEL_SEED` to revisit a trail.

```sh
PIXEL_SEED=21 ./build/slop --fireside
PIXEL_WEATHER=snow FOREST=birch ./build/slop --classic
```

The weather presets are `clear`, `rain` and `snow`. The forest overrides are `fir`, `pine`, `bare` and `birch`. Leave both unset for the usual winter walk. The classic look uses the original shapes and colors. The default look paints the scene with individual brush marks.

## Change the walk while it runs

The painted forest follows a daily cycle on the Mac’s local clock. Night fades into dawn from 05:45 to 06:15, morning into daylight from 08:00 to 09:00, daylight into sunset from 16:00 to 17:00, and sunset into night from 17:45 to 18:15. These are fixed artistic timings. Walking speed and position are independent of the clock.

Start with the [example schedule](show.example.json). The local copy is ignored by Git.

~~~sh
test -f show.local.json || cp show.example.json show.local.json
./build/slop --check-schedule show.local.json
PIXEL_SEED=21 ./build/slop --fireside --schedule show.local.json
~~~

Edit and save the local copy while the window stays open. This example turns down the snow and mist around sunrise, then shakes the branches at seven.

~~~json
{
  "base": { "sky": "auto", "snow": 1, "lights": 1, "mist": 1 },
  "scenes": [
    { "from": "05:45", "until": "07:30", "snow": 0.3, "mist": 0.5, "fade": 90 }
  ],
  "events": [
    { "at": "07:00", "effect": "shake" }
  ]
}
~~~

- **Base** sets the usual look. Sky can be auto, night, dawn, day or sunset. Snow and mist range from 0 to 2, and garland lights from 0 to 1. Each starts at 1. Reducing falling snow leaves the snow cover in place.
- **Scenes** override only the named settings. Use 24-hour local times with optional seconds. Scenes repeat daily, can span midnight and cannot overlap. Fade is seconds at each end, up to half the scene. It defaults to 10 seconds or half the scene, whichever is shorter. Set it to 0 for a cut.
- **Events** trigger once when the clock reaches their time each day. Use shake for falling branch snow and sizzle for flickering bulbs. Past effects are skipped at startup and after long pauses.

The file can hold up to 256 scenes and 256 events within 64 KiB. A background task checks it twice a second. Valid edits ease in over two seconds. A missing, partial or invalid file leaves the last accepted plan running. The window starts with natural settings if the initial file fails validation. Diagnostics go to standard error. Save a complete document with an editor that replaces files atomically. Remove a future cue to cancel it.

Rehearse a particular time with a separate still. The walk position below is seven seconds into the trail.

~~~sh
PIXEL_SEED=21 ./build/slop --schedule show.local.json --frame sunrise.png 7 06:00 640x360
~~~

For live code changes to **raw video**, see [switching renderer builds](docs/director.md). A window or pipe already launched with an older executable keeps that executable. Enabling the schedule reader or director requires opting in at launch.

## Library Fall

![Looking down between the library galleries as readers and loose pages fall past](docs/library.jpg)

Steven L. Peck’s *A Short Stay in Hell* inspired this fall between two walls of books. You start at terminal speed. Other readers dive past you, reach out and sometimes collide with you. Clip a shelf and you can send a book tumbling through the shaft. A weak binding can split and scatter its pages.

```sh
./build/slop --library
./build/slop --library-cover
```

The first-person fall steers itself. Tap **←** or **→** to bank and **D** to dive. Impacts can spin the camera. For a steadier view, `--library-cover` follows a single silhouette from a distance. **Space** pauses either view and **Esc** quits.

To see a book break apart, run `PIXEL_SEED=17543 ./build/slop --library` and let it fall for about 33 seconds without steering. Both views support `--frame` and `--raw`. The required hour argument only affects forest lighting. These commands export the breakup and the view pictured above.

```sh
PIXEL_SEED=17543 ./build/slop --library --frame pages.png 33.25 12 1920x1080
PIXEL_SEED=17543 ./build/slop --library --frame stacks.png 448.05 12 1600x900
```

To change the way bodies move, start in [LibraryBody.swift](src/LibraryBody.swift). The flight controls, other readers, books and ink shaders live in [LibraryFall.swift](src/LibraryFall.swift).

## Three Worlds

![Asteroid steps in space, coral steps under water and a circuit board staircase above the clouds](docs/worlds.jpg)

Follow a staircase through space, the ocean and a machine in the clouds. The route chooses a fork at each landing. Sometimes the stairs curl around and carry you along the underside. Climb through the station to reach the reef, pass through a volcanic vent to enter the machine, then ride the lift back to space.

```sh
./build/slop --worlds
PIXEL_STAIRS_WORLD=water ./build/slop --worlds
PIXEL_STAIRS_WORLD=machine PIXEL_STAIRS_MACHINE=quartz ./build/slop --worlds
```

`PIXEL_STAIRS_WORLD` picks the starting world. The default is `galaxy`. Set `PIXEL_STAIRS_MACHINE` to `silicon` (the default), `metal` or `quartz` to change the machine steps. **Space** pauses the walk and **Esc** quits.

Use `PIXEL_SEED` to repeat a route. With seed 21 and the default settings, look for the eel around 219 seconds, a moving switch around 561 seconds and the lift around 705 seconds. You can jump straight to a moment with `--frame` or use `--raw` for a clip.

```sh
PIXEL_SEED=21 ./build/slop --worlds --frame switch.png 561 11 1600x900
```

[StairWorld.swift](src/StairWorld.swift) generates the route, the moving junctions and the creatures. [StairShaders.swift](src/StairShaders.swift) draws the surfaces, clouds and electrical signals.

## Ascent

![The runner’s view through a rotating steel collar toward a fork in the industrial city](docs/ascent.jpg)

Start on mossy steps under pines. Follow the hillside past houses, a strip mall and apartment blocks into the pipe yards, then run through two factory halls and out onto the rooftops. The city still has moving freight lifts, switchbacks, flooded viaducts, forks and the occasional upside-down flight. The route and the weather change with each climb.

[AscentScenery.swift](src/AscentScenery.swift) divides each side of the road into lots by distance. One side can already have storefronts while the other still has porches and pines. Each climb changes the spacing, building shapes and which side develops first. Open trusses lead into the factory, then the walls give way to windows and the roof breaks up overhead.

Above the last roof, the rain clears. Amber lights mark the [orbital lock](src/AscentLaunch.swift). Its doors open, the collars turn blue and loose bolts lift from the deck. The runner takes long, low-gravity bounds over the curve of Earth. The Eye is a station at the end of the orbital stairs. Its iris opens around the runway. Dive headfirst from the far edge, bring the hands together over the curve of Earth, then open out to ride the glow of re-entry through two layers of cloud. The runner flares over the trees, lands in a clearing and rolls straight into the next climb.

Each circuit takes about five minutes. The districts stay in order while the terrain, obstacles and weather change. [AscentJourney.swift](src/AscentJourney.swift) compresses the distance back to Earth to fit the run. It uses a short push off the lip, acceleration to a steady dive and a five-second landing flare. [AscentOrbit.swift](src/AscentOrbit.swift) positions the station and the next forest relative to the same flight.

Ascent follows her in third person through the entire run, including the dive and return to the forest. Some long jumps and wall runs drop onto a lower deck with six level strides before the stairs resume. She plants a hand, rolls over one shoulder and comes up running. The camera stays upright through the roll. Use `--ascent-pov` to see the full rotation through her eyes. The original `--ascent-chase` flag still selects third person.

Through her eyes, each climb begins on open ground. For the first 40 seconds or so there is no path to follow. She picks her own way over the forest floor, across a creek and through three streets of sheds, fences and gardens, and the stairs begin in the last road. Each climb draws one of several lines over the same land. [AscentOpen.swift](src/AscentOpen.swift) chooses the line, finds a tread where the stairs can take over and blends her movement across the join. The lines were recorded with [faith_move](https://github.com/tnrjns/faith-runner), an MIT-licensed first-person movement controller. [AscentOpenData.swift](src/AscentOpenData.swift) holds them with the land. Third person still starts on the stairs.

The route also reserves space for a bar swing, a cat leap onto a ledge or a 3.18 m wall climb. The runner jumps to the first hold, walks the boots up the face and reaches hand over hand before pressing out on top. In a linked pair the runner has six to eight strides to recover. The bend and the next hold determine which arm leads, so a right-handed catch can lead straight into another one. [AscentTransfer.swift](src/AscentTransfer.swift) shares grip positions with the scenery and both cameras. [AscentHands.swift](src/AscentHands.swift) sets wrist rotation, thumb opposition and the bend at each finger joint.

She carries her running stride across the narrow beams above the shafts. On a chute she sits back, skims downhill on her heels and brakes into the next stairs. [AscentPassage.swift](src/AscentPassage.swift) sets the spacing between contacts. [AscentTraverse.swift](src/AscentTraverse.swift) places each shoe along the slide.

On an open flight she can also plant the outside shoe on a bank and cut across the old line. [AscentCut.swift](src/AscentCut.swift) turns the actual stairs by a continuous choice of angles, from about 38° to 129° either way. The camera takes a wider line to keep her feet in view.

On a clear flight she takes two stairs at a time, then shortens her stride for a precise takeoff. [AscentStride.swift](src/AscentStride.swift) chooses the footholds. [AscentDynamics.swift](src/AscentDynamics.swift) carries the hips between them under gravity. The heel lifts around a planted toe and the opposite elbow swings with the driving knee. The route clock keeps running at the same speed.

Launch without a seed for a fresh route. Keep the seed and elapsed time to revisit a moment or switch cameras. **Space** pauses and **Esc** quits.

```sh
./build/slop --ascent
PIXEL_SEED=21 ./build/slop --ascent-pov
PIXEL_SEED=21 ./build/slop --ascent --frame ascent.png 18.17 12 1600x900
```

Ascent runs on elapsed time, independent of the forest clock. To find a particular moment, change the seed and the seconds after the file name in the frame command. These times are for `--ascent`. In first person, the open run covers roughly the first 45 seconds of every climb.

| Seed | Seconds | What to look for |
| --- | ---: | --- |
| 21 | 1.91 | A vault over timber |
| 42 | 2.85–4.21 | A left shoulder roll off the wall |
| 17543 | 4.25–6.59 | The camera swings alongside her for the hand-over-hand climb out of the ravine |
| 17543 | 8.93 | A right kick turn between the pines |
| 21 | 9.33–10.59 | A long jump ending in a right shoulder roll |
| 17543 | 12.95–17.35 | A downhill slide through the trees |
| 17543 | 26.45–30.38 | An open sprint into the next bar swing |
| 21 | 28.50–35.34 | A cat leap and pull-up leading into a bar swing |
| 21 | 43 | Hillside houses and utility poles |
| 21 | 60 | The shopping strip at sundown |
| 17543 | 70.49–74.89 | A steel chute down past the storefronts |
| 17543 | 84.61–89.59 | A run across a narrow beam above a shaft |
| 42 | 81.66 | A courier on the other fork |
| 21 | 101.56 | A walking foundry crossing the skyline |
| 21 | 125.51 | Riding the lift |
| 21 | 142 | The enclosed fan hall |
| 73 | 184.63 | A rooftop flight turning into place |
| 149 | 204.84 | A spiral around a freight lift |
| 4 | 206.50 | The inverted return |
| 17543 | 211.55–219.58 | Slide toward the orbital lock and launch into low gravity |
| 21 | 228 | Orbital stairs and a solar array |
| 21 | 243 | The Eye ahead of the runway |
| 21 | 249 | Running through the open iris |
| 21 | 254.18 | Takeoff from the lip |
| 21 | 258 | Headfirst above the planet, arms extended |
| 21 | 268 | Re-entry over the clouds |
| 21 | 291 | Flaring into the next clearing |
| 21 | 292.07–293.3 | Touchdown and a shoulder roll under the pines |

[AscentRoute.swift](src/AscentRoute.swift) generates a bounded neighbourhood around the runner. Both cameras and the moving stairs share those foot positions. Tune the stride and weather in [AscentMotion.swift](src/AscentMotion.swift), the drive assemblies in [AscentMachines.swift](src/AscentMachines.swift) and the rare sightings in [AscentEncounters.swift](src/AscentEncounters.swift). One climb in each pair goes through a shuttered district. The next lift or turntable restarts the machinery.

See [Reading the run](docs/ascent-motion.md) for animation references and four moments to study on seed `17543`. The [Ascent pre-mortem](docs/ascent-premortem.md) covers camera clearance, hand placement, repetition and replay checks.

## A fireside mod

![Sam in a cap and Steve in sunglasses seated at microphones around a campfire](docs/camp.jpg)

`--fireside` seats Sam and Steve from Pyre Divers at the early camp and roughly one in three later fires. Other clearings keep their elves. For an uninterrupted close-up, run `./build/slop --fireside-portrait`. It frames a known clearing on seed 21, with animated gestures and silent conversation.

To make your own guests, open [Fireside.swift](src/Fireside.swift). A sitter is a collection of tapered lines and ovals measured in metres from the flames. The same coordinates work on either side. Change the jacket colors, draw a different hat, or change the speaking rhythm. Run `./build.sh` again and use the portrait view to inspect the result. The drawings are procedural and require no photos.

Other good places to start are [Woodland.swift](src/Woodland.swift) for camp placement, [WinterCrossing.swift](src/WinterCrossing.swift) for ice and bridges, [Snow.swift](src/Snow.swift) for accumulation, and [BrushForest.swift](src/BrushForest.swift) for how primitives turn into paint. [main.swift](src/main.swift) ties the world, camera, light and GPU together. The forest’s Metal source lives in [shaders.swift](src/shaders.swift).

## Export a still or a clip

The last three arguments to `--frame` are scene time in seconds, local time (hour from 0 to 23, HH:mm or HH:mm:ss), and pixel dimensions.

```sh
PIXEL_SEED=21 ./build/slop --frame creek.png 99 17 1920x1080
./build/slop --fireside-portrait --frame fire.png 7 21 1280x720
```

For a 15-second silent clip, pipe frames to a separate FFmpeg installation. This exports only the rendered image. Other windows and audio devices stay out of the recording.

```sh
PIXEL_SEED=21 ./build/slop --raw 1280 720 30 450 94 17 |
  ffmpeg -f rawvideo -pix_fmt bgra -s 1280x720 -framerate 30 -i pipe:0 \
    -an -c:v h264_videotoolbox -b:v 8M -pix_fmt yuv420p -movflags +faststart creek.mp4
```

The six raw arguments are width, height, fps, frame count, start time and hour. Use a width divisible by 16 and an even height. A positive count renders exact time steps as fast as possible. Use zero for paced, continuous output and `now` for the local clock.

Put `--schedule FILE` before `--raw` to enable edits during export. With a schedule, a numeric clock advances from the specified time as the walk advances. Without a schedule the numeric clock stays fixed. Use `now` for real-time lighting.

## Check a change

The library checks cover flight, collisions, book breakups, replay and both camera views. The Three Worlds checks cover connected flights of stairs, switch clearances, transitions and replay after seeking backwards.

Run `./test.sh` on a Mac with a working Metal device and Python 3.9 or newer. It rebuilds, checks forest and wildlife rules, tests motion on the trail, sky and water, exercises snow and light effects, and checks fireside and export modes. It also simulates a day, edits the schedule during rendering and rehearses a build switch and recovery in a temporary directory.

[MIT licensed](LICENSE). Fork it, make a new trail, and share what you build.
