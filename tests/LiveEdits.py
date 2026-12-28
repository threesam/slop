"""Exercise live schedule edits on a running Metal renderer."""
import os
from pathlib import Path
import shutil
import signal
import subprocess
import tempfile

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
