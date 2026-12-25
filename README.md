# slop

A quiet, procedurally painted Christmas walk for macOS. The trail keeps growing as you follow it. Snow deepens up the mountain, deer step out of your way, and a bend in the path might lead to a frozen creek or a couple of bears fishing.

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

The walk is silent and runs offline. Its clock follows local daylight, dusk, night and dawn. Every launch picks a fresh seed. Set `PIXEL_SEED` to revisit a trail.

```sh
PIXEL_SEED=21 ./build/slop --fireside
PIXEL_WEATHER=snow FOREST=birch ./build/slop --classic
```

The weather presets are `clear`, `rain` and `snow`. The forest overrides are `fir`, `pine`, `bare` and `birch`. Leave both unset for the usual winter walk. The classic look uses the original shapes and colors. The default look paints the scene with individual brush marks.

## A fireside mod

![Sam in a cap and Steve in sunglasses seated at microphones around a campfire](docs/camp.jpg)

`--fireside` seats Sam and Steve from Pyre Divers at the early camp and roughly one in three later fires. Other clearings keep their elves. For an uninterrupted close-up, run `./build/slop --fireside-portrait`. It frames a known clearing on seed 21, with animated gestures and silent conversation.

To make your own guests, open [Fireside.swift](src/Fireside.swift). A sitter is a collection of tapered lines and ovals measured in metres from the flames. The same coordinates work on either side. Change the jacket colors, draw a different hat, or change the speaking rhythm. Run `./build.sh` again and use the portrait view to inspect the result. The drawings are procedural and require no photos.

Other good places to start are [Woodland.swift](src/Woodland.swift) for camp placement, [WinterCrossing.swift](src/WinterCrossing.swift) for ice and bridges, [Snow.swift](src/Snow.swift) for accumulation, and [BrushForest.swift](src/BrushForest.swift) for how primitives turn into paint. [main.swift](src/main.swift) ties the world, camera, light and GPU together. The Metal source lives in [shaders.swift](src/shaders.swift).

## Export a still or a clip

The last three arguments to `--frame` are walk time in seconds, hour of day from 0 to 23, and pixel dimensions.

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

Run `./test.sh` on a Mac with a working Metal device. It rebuilds, checks the forest and wildlife rules, tests motion on the trail, sky and water, exercises the snow and light effects and checks the fireside and export modes.

[MIT licensed](LICENSE). Fork it, make a new trail, and share what you build.
