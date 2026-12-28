# Switch renderer builds during a walk

For changes to sky, snow, mist, lights or effect times, [edit the schedule](../README.md#change-the-walk-while-it-runs). It runs inside the existing renderer. Use the optional director when a Swift or Metal change needs a new executable.

## Rehearse first

The director must own the raw video pipe from the start. It cannot attach to a running window, encoder input or older walk. Rehearse separately before connecting it to a real output. The director has no encoder, streaming service, audio input or screen capture.

Build the app and prepare a local schedule. Run the copy step only if you need a new local file.

~~~sh
./build.sh
test -f show.local.json || cp show.example.json show.local.json
./build/slop --check-schedule show.local.json
~~~

In one terminal, start a disposable, silent walk. Sending the output to /dev/null discards the video. Control messages appear in the same terminal. Python 3.9 or newer is required.

~~~sh
PIXEL_SEED=21 python3 director.py run --fireside --schedule show.local.json \
  --width 640 --height 360 --fps 24 --start 7 > /dev/null
~~~

In a second terminal, edit the source, build it and inspect a frame. Each successful build replaces the local executable atomically. Failed builds leave the previous one in place.

~~~sh
./build.sh && PIXEL_SEED=21 ./build/slop --fireside --schedule show.local.json \
  --frame build/rehearsal.png 7 16:30 640x360
~~~

When ready, choose one command.

| Command | Result |
| --- | --- |
| `python3 director.py queue` | Snapshot the current build, test it alongside the running one and switch when ready. |
| `python3 director.py queue --at 16:30:00` | Snapshot now and target the next occurrence of that local time. Allow at least 30 seconds of lead time. |
| `python3 director.py cancel` | Cancel a pending switch, including one already warming up. |
| `python3 director.py rollback` | Cancel a pending switch and return to the previous renderer if it is available. |

A command receipt confirms delivery. Check the first terminal for the actual switch, rejection or rollback. A repeated local time targets the next occurrence still ahead. A skipped hour moves the cue to the next day with that time. One build can be queued at a time. A new request supersedes the pending one. Later compilations cannot alter a queued snapshot. Stopping the director discards the queue. Ctrl-C ends this rehearsal.

## What stays continuous

- The director writes only BGRA pixels to standard output. It defaults to 1280 × 720 at 24 fps. Set the downstream raw video consumer to the same dimensions and frame rate. Keep logs on standard error.
- Each worker receives the same seed, position, frame index, local clock and schedule path. A separate thread collects up to four complete frames ahead from each process. A late or incomplete frame cannot reach the output.
- A candidate starts up to 30 seconds before its target. It needs one full second of consecutive, correctly numbered frames. A missed deadline, broken protocol, failed launch or active renderer underrun during warmup cancels the switch. An invalid initial schedule prevents a new worker from taking over.
- The previous renderer follows along for five seconds after a switch. Then it waits without rendering until needed. Waking it may hold the last complete frame briefly. Starting another warmup retires this backup to keep at most two renderers working. If neither renderer supplies a frame, the last complete image repeats and a warning appears.
- If the only renderer exits, queue a working build. The director keeps sending the last complete frame while it validates the replacement, then resumes at the current point in the walk.
- A timed switch expires after one frame plus 10 ms of scheduling tolerance. A sleeping Mac or blocked video pipe can miss the cue. To bound memory when rebuilding a long trail, a new renderer can join up to 90 days into a session. Normal playback can continue beyond that.
- The director checks timing and frame boundaries. It cannot judge artwork or restore private animation state from a different program. A change to how the trail is generated can change the view, and a one-shot effect already in progress may end at a switch. Preview visually, avoid switching during effects and test with the target resolution and GPU load.

The control socket is local to one checkout in the private build directory. Queue only code you trust. The JSON schedule accepts visual settings and effect names only. It cannot launch a build. A clean checkout of the same source with a separate build folder can be used for isolated rehearsals.
