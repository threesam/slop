"""Isolated protocol test. Encode a build ID and the requested index into every pixel."""
from datetime import datetime, timedelta
import os
from pathlib import Path
import runpy
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parent.parent
PIXELS = 64 * 64
FPS = 10
SOURCE = r'''#!/usr/bin/env python3
import os, struct, sys
assert os.environ["PIXEL_SEED"] == "123"
version = VERSION
first = None
for line in sys.stdin:
    n, clock = line.split()
    n = int(n)
    if first is None:
        first = n
    if version == 3 and n - first > 25:
        # A bad build can even fail in the middle of a frame after promotion.
        sys.stdout.buffer.write(f"frame {n}\npartial".encode())
        sys.exit()
    if version == 4:
        sys.stdout.buffer.write(f"frame {n+1}\n".encode())
        sys.exit()
    sys.stdout.buffer.write(f"frame {n}\n".encode() + struct.pack("<I", version << 24 | n) * 4096)
    sys.stdout.buffer.flush()
'''


def timed_out(*_):
    raise TimeoutError("no progress from director")


signal.signal(signal.SIGALRM, timed_out)
signal.alarm(50)
next_time = runpy.run_path(str(ROOT / "director.py"))["next_time"]
original_zone = os.environ.get("TZ")
try:
    os.environ["TZ"] = "America/Chicago"
    time.tzset()
    second_hour = datetime(2027, 11, 7, 1, 5, fold=1).timestamp()
    assert next_time("01:30", second_hour) == second_hour + 25*60
    spring = datetime(2027, 3, 13, 16).timestamp()
    assert next_time("02:30", spring) == datetime(2027, 3, 15, 2, 30).timestamp()
finally:
    if original_zone is None:
        os.environ.pop("TZ")
    else:
        os.environ["TZ"] = original_zone
    time.tzset()

with tempfile.TemporaryDirectory() as tmp:
    folder = Path(tmp)
    shutil.copy2(ROOT / "director.py", folder / "director.py")
    (folder / "build").mkdir()

    def build(number):
        target = folder / "build/slop"
        target.write_text(SOURCE.replace("VERSION", str(number)))
        target.chmod(0o700)

    def command(*args, reject=False):
        result = subprocess.run([sys.executable, "director.py", *args], cwd=folder,
                                capture_output=True, timeout=4)
        assert (result.returncode != 0) == reject, result.stderr

    def snapshots():
        return list((folder / "build/.director").glob("*/*"))

    index = 0

    def read_frame(*allowed):
        global index
        frame = proc.stdout.read(PIXELS * 4)
        assert len(frame) == PIXELS * 4
        value, = struct.unpack("<I", frame[:4])
        assert frame == frame[:4] * PIXELS, "partial frame contaminated output"
        assert value & 0xffffff == index, (index, value)
        index += 1
        version = value >> 24
        assert version in allowed, (version, allowed)
        return version

    def until(before, after):
        for _ in range(70):
            if read_frame(before, after) == after:
                return
        raise AssertionError(f"no switch from {before} to {after}")

    build(1)
    os.environ["PIXEL_SEED"] = "123"
    private = folder / "build/.director"
    private.mkdir()
    private.chmod(0o755)
    command("run", reject=True)
    assert not (private / "lock").exists()
    private.chmod(0o700)
    with (folder / "director.log").open("wb") as log:
        proc = subprocess.Popen([sys.executable, "director.py", "run", "--width", "64",
                                 "--height", "64", "--fps", str(FPS)], cwd=folder,
                                stdout=subprocess.PIPE, stderr=log)
        try:
            read_frame(1)
            command("run", reject=True)
            command("queue", "--at", "25:01", reject=True)
            build(2)
            initial = snapshots()
            assert len(initial) == 1
            later = (datetime.now() + timedelta(minutes=3)).strftime("%H:%M:%S")
            command("queue", "--at", later)
            command("queue", "--at", later)
            command("cancel")
            for _ in range(8):
                read_frame(1)
            assert snapshots() == initial, "superseded or canceled build left on disk"
            # A warmed worker must not switch late after the consumer stalls.
            missed = (datetime.now() + timedelta(seconds=4)).replace(microsecond=0)
            command("queue", "--at", missed.strftime("%H:%M:%S"))
            for _ in range(18):
                read_frame(1)
            time.sleep(max(0, missed.timestamp() + 0.5 - time.time()))
            for _ in range(10):
                read_frame(1)
            assert "Missed switch deadline" in (folder / "director.log").read_text()
            at = (datetime.now() + timedelta(seconds=4)).replace(microsecond=0)
            command("queue", "--at", at.strftime("%H:%M:%S"))
            build(4)  # A later build must never change the scheduled snapshot.
            until(1, 2)
            assert 0 <= time.time() - at.timestamp() < 1, "switched at the wrong time"
            for _ in range(55):
                read_frame(2)
            command("rollback")  # The backup is parked by now.
            until(2, 1)
            command("queue")  # wrong frame header
            for _ in range(15):
                read_frame(1)
            build(3)
            command("queue")
            until(1, 3)
            until(3, 1)
            for _ in range(4):
                read_frame(1)
            assert snapshots() == initial, "retired or rejected build left on disk"
        finally:
            proc.terminate()
            proc.wait(timeout=5)
            proc.stdout.close()
            messages = (folder / "director.log").read_text()
            print(messages.strip())
    assert "Pending switch cancelled" in messages and "Rejected replacement" in messages
    assert "Returned to backup" in messages and "Holding last" not in messages
    assert not (folder / "build/.director/control").exists()
    print(f"{index} consecutive frames including scheduled switch, parked rollback and crash recovery")

    # The sole worker dies mid-frame. Keep its last complete image until
    # a queued build has produced a full second of correctly numbered frames.
    build(3)
    index = 0
    with (folder / "recovery.log").open("wb") as log:
        proc = subprocess.Popen([sys.executable, "director.py", "run", "--width", "64",
                                 "--height", "64", "--fps", str(FPS)], cwd=folder,
                                stdout=subprocess.PIPE, stderr=log)
        try:
            for _ in range(26):
                read_frame(3)
            held = struct.pack("<I", 3 << 24 | 25) * PIXELS
            assert proc.stdout.read(PIXELS * 4) == held
            index += 1
            build(2)
            command("queue")
            for _ in range(50):
                frame = proc.stdout.read(PIXELS * 4)
                if frame != held:
                    assert frame == struct.pack("<I", 2 << 24 | index) * PIXELS
                    break
                index += 1
            else:
                raise AssertionError("queued renderer did not recover the failed show")
        finally:
            proc.terminate()
            proc.wait(timeout=5)
            proc.stdout.close()
    print("Fresh build restored output after the only renderer died")
