"""Exercise a running Metal renderer, then rehearse a switch without any encoder."""
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parent.parent
SIZE = 320 * 180 * 4
os.environ["PIXEL_SEED"] = "21"

def timeout(*_):
    raise TimeoutError("renderer did not advance")


signal.signal(signal.SIGALRM, timeout)
signal.alarm(120)


def read_frames(proc, count):
    last = None
    for _ in range(count):
        frame = proc.stdout.read(SIZE)
        assert len(frame) == SIZE and frame != last, "missing, partial or held frame"
        last = frame
    return last


def stop(proc):
    proc.terminate()
    proc.wait(timeout=5)
    proc.stdout.close()


with tempfile.TemporaryDirectory() as tmp:
    stage = Path(tmp)
    (stage / "build").mkdir()
    shutil.copy2(ROOT / "build/slop", stage / "build/slop")
    shutil.copy2(ROOT / "director.py", stage / "director.py")
    plan = stage / "show.json"
    plan.write_text('{"base":{"sky":"day","snow":0}}')
    with (stage / "schedule.log").open("wb") as log:
        proc = subprocess.Popen(["build/slop", "--schedule", str(plan), "--raw",
                                 "320", "180", "10", "0", "7", "12:00"],
                                cwd=stage, stdout=subprocess.PIPE, stderr=log)
        try:
            day = read_frames(proc, 10)
            plan.write_text('{"base":')
            read_frames(proc, 10)
            plan.write_text('{"base":{"sky":"night","snow":2}}')
            night = read_frames(proc, 32)
            assert sum(night) < 0.9 * sum(day), "accepted night edit did not change lighting"
        finally:
            stop(proc)
    output = (stage / "schedule.log").read_text()
    assert output.count("Schedule accepted") == 2 and "Schedule ignored" in output, output
    print("52 complete, changing frames through live edits on one renderer", flush=True)

    def request(*args):
        subprocess.run([sys.executable, "director.py", *args], cwd=stage, check=True,
                       stdout=subprocess.DEVNULL, timeout=5)

    def wait_for(message, seconds=35):
        limit = time.monotonic() + seconds
        while message not in (stage / "switch.log").read_text():
            if time.monotonic() >= limit:
                raise AssertionError((stage / "switch.log").read_text())
            read_frames(proc, 1)

    with (stage / "switch.log").open("wb") as log:
        proc = subprocess.Popen([sys.executable, "director.py", "run", "--fireside",
                                 "--schedule", str(plan), "--width", "320", "--height", "180",
                                 "--fps", "8", "--start", "7"], cwd=stage,
                                stdout=subprocess.PIPE, stderr=log)
        try:
            read_frames(proc, 6)
            request("queue")
            wait_for("Switched at frame")
            read_frames(proc, 8)
            request("rollback")
            wait_for("Rolled back")
            read_frames(proc, 8)
            # Only the isolated test copy changes. This build produces half a header.
            (stage / "build/slop").write_text("#!/bin/sh\nprintf fram\n")
            request("queue")
            wait_for("Rejected replacement")
            read_frames(proc, 8)
        finally:
            stop(proc)
    output = (stage / "switch.log").read_text()
    assert "Holding last" not in output and "Traceback" not in output, output
    print(output.strip())
    print("Real renderer switch, rollback and broken candidate checks passed")
