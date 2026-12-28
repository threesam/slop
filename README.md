# slop

Three procedural scenes for macOS. Each runs offline and in silence.

| Scene | Run after building |
| --- | --- |
| [Christmas Forest](#take-a-walk) | `./build/slop` |
| [Library Fall](#library-fall) | `./build/slop --library` |
| [Three Worlds](#three-worlds) | `./build/slop --worlds` |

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

The forest clock follows local daylight, dusk, night and dawn. Every launch picks a fresh seed. Set `PIXEL_SEED` to revisit a trail.

```sh
PIXEL_SEED=21 ./build/slop --fireside
PIXEL_WEATHER=snow FOREST=birch ./build/slop --classic
```

The weather presets are `clear`, `rain` and `snow`. The forest overrides are `fir`, `pine`, `bare` and `birch`. Leave both unset for the usual winter walk. The classic look uses the original shapes and colors. The default look paints the scene with individual brush marks.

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

## A fireside mod

![Sam in a cap and Steve in sunglasses seated at microphones around a campfire](docs/camp.jpg)

`--fireside` seats Sam and Steve from Pyre Divers at the early camp and roughly one in three later fires. Other clearings keep their elves. For an uninterrupted close-up, run `./build/slop --fireside-portrait`. It frames a known clearing on seed 21, with animated gestures and silent conversation.

To make your own guests, open [Fireside.swift](src/Fireside.swift). A sitter is a collection of tapered lines and ovals measured in metres from the flames. The same coordinates work on either side. Change the jacket colors, draw a different hat, or change the speaking rhythm. Run `./build.sh` again and use the portrait view to inspect the result. The drawings are procedural and require no photos.

Other good places to start are [Woodland.swift](src/Woodland.swift) for camp placement, [WinterCrossing.swift](src/WinterCrossing.swift) for ice and bridges, [Snow.swift](src/Snow.swift) for accumulation, and [BrushForest.swift](src/BrushForest.swift) for how primitives turn into paint. [main.swift](src/main.swift) ties the world, camera, light and GPU together. The forest’s Metal source lives in [shaders.swift](src/shaders.swift).

## Export a still or a clip

The last three arguments to `--frame` are scene time in seconds, hour of day from 0 to 23, and pixel dimensions.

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

## Check a change

The library checks cover flight, collisions, book breakups, replay and both camera views. The Three Worlds checks cover connected flights of stairs, switch clearances, transitions and replay after seeking backwards.

Run `./test.sh` on a Mac with a working Metal device. It rebuilds, checks the forest and wildlife rules, tests motion on the trail, sky and water, exercises the snow and light effects and checks the fireside and export modes.

[MIT licensed](LICENSE). Fork it, make a new trail, and share what you build.
