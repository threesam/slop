#!/usr/bin/env python3
"""Optional, local-only raw video director. Every output frame is one complete BGRA image."""
import argparse
from datetime import datetime, timedelta
import fcntl
import os
from pathlib import Path
import queue
import secrets
import shutil
import signal
import socket
import stat
import subprocess
import sys
import tempfile
import threading
import time

SOCKET = "build/.director/control"
LEAD = 4  # frames ahead per renderer
WARMUP = 30  # seconds before a timed switch


def log(message):
    print(message, file=sys.stderr, flush=True)


def next_time(value, now=None):
    """Next occurrence on the director's local clock, including across midnight."""
    fmt = "%H:%M" if len(value) == 5 else "%H:%M:%S"
    parsed = datetime.strptime(value, fmt)
    if parsed.strftime(fmt) != value:
        raise ValueError("use HH:mm or HH:mm:ss")
    if now is None:
        now = time.time()
    today = datetime.fromtimestamp(now).date()
    # A wall time can occur twice in autumn or not at all in spring.
    # Tomorrow itself may be the skipped day, so also try the day after.
    for offset in range(3):
        when = datetime.combine(today + timedelta(days=offset), parsed.time())
        for fold in (0, 1):
            stamp = when.replace(fold=fold).timestamp()
            if stamp > now and datetime.fromtimestamp(stamp) == when:
                return stamp
    raise ValueError("no upcoming local occurrence")


def discard_snapshot(path):
    try:
        path.unlink(missing_ok=True)
    except OSError as error:
        # The session directory gets another cleanup attempt at shutdown.
        log(f"Could not remove retired renderer ({error.strerror})")


def snapshot(directory):
    # Only the local build can become a renderer. Never execute a path from
    # a schedule or a control message. Later builds cannot alter this copy.
    path = Path(directory) / secrets.token_hex(12)
    try:
        shutil.copyfile("build/slop", path)
        path.chmod(0o700)
    except OSError:
        discard_snapshot(path)
        raise
    return path


def control(listener, commands, directory):
    # Keep control I/O, file copies and validation off the video thread.
    while True:
        try:
            connection, _ = listener.accept()
        except OSError:
            return
        with connection:
            connection.settimeout(1)
            build = None
            try:
                parts = connection.makefile("rb").readline(64).decode("ascii").split()
                if parts in (["cancel"], ["rollback"]):
                    command = (parts[0], None, None)
                elif len(parts) in (1, 2) and parts[0] == "queue":
                    at = next_time(parts[1]) if len(parts) == 2 else None
                    build = snapshot(directory)
                    command = ("queue", build, at)
                else:
                    raise ValueError("invalid command")
                commands.put_nowait(command)
                reply = "Request received"
            except (ValueError, OSError, queue.Full):
                if build is not None:
                    discard_snapshot(build)
                reply = "Request rejected. Check the build, time and director log."
            try:
                connection.sendall(reply.encode("ascii"))
            except OSError:
                pass


class Renderer:
    """The worker alone can block on the renderer. Discard any frames that arrive late."""
    def __init__(self, build, args, first):
        self.build = build
        self.args = args
        self.size = args.width * args.height * 4
        self.ready = threading.Condition()
        self.frames = {}
        self.first = first
        self.wall = time.time()
        self.process = None
        self.failed = self.stopped = False
        threading.Thread(target=self.render, daemon=True).start()

    def render(self):
        args = self.args
        cmd = [str(self.build), "--driven"]
        if args.fireside:
            cmd.append("--fireside")
        if args.schedule:
            cmd += ["--schedule", args.schedule]
        cmd += ["--raw", str(args.width), str(args.height), str(args.fps), "0", str(args.start), "now"]
        try:
            proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
            self.process = proc
            index = self.first
            while True:
                with self.ready:
                    self.ready.wait_for(lambda: self.stopped or index < self.first + LEAD)
                    if self.stopped:
                        break
                    index = max(self.first, index)
                    wall = self.wall + (index - self.first) / args.fps
                proc.stdin.write(f"{index} {wall:.6f}\n".encode("ascii"))
                proc.stdin.flush()
                if proc.stdout.readline(48) != f"frame {index}\n".encode("ascii"):
                    break
                data = proc.stdout.read(self.size)
                if len(data) != self.size:
                    break
                with self.ready:
                    if index >= self.first:
                        self.frames[index] = data
                        self.ready.notify_all()
                index += 1
        except OSError:
            pass
        finally:
            with self.ready:
                self.failed = True
                self.ready.notify_all()
            if self.process:
                self.process.kill()
                self.process.wait()
                self.process.stdin.close()
                self.process.stdout.close()
            discard_snapshot(self.build)

    def prime(self):
        with self.ready:
            self.ready.wait_for(lambda: self.failed or len(self.frames) >= LEAD, timeout=30)
            if self.failed or len(self.frames) < LEAD:
                raise SystemExit("Initial build did not produce complete frames")

    def take(self, index, wall):
        with self.ready:
            # A parked backup has only its old buffer. Wake it at the
            # current trail position instead of rendering the missed walk.
            if index > self.first:
                self.frames.clear()
            data = self.frames.pop(index, None)
            self.first = index + 1
            self.wall = wall + 1 / self.args.fps
            self.ready.notify_all()
            return data

    def stop(self):
        with self.ready:
            self.stopped = True
            self.ready.notify_all()
        if self.process:
            self.process.kill()


def broadcast(args, commands, initial):
    active = Renderer(initial, args, 0)
    candidate = backup = pending = last = None
    index = matches = misses = hot_until = 0
    rolling_back = False
    try:
        active.prime()
        tick = time.monotonic()
        log("Director ready")
        while True:
            delay = tick - time.monotonic()
            if delay > 0:
                time.sleep(delay)
            # A blocked consumer must not cause a burst of overdue frames.
            tick = max(time.monotonic(), tick + 1 / args.fps)
            wall = time.time()
            try:
                action, build, at = commands.get_nowait()
                if candidate:
                    candidate.stop()
                    candidate = None
                if pending:
                    discard_snapshot(pending[0])
                    pending = None
                rolling_back = False
                if action == "queue":
                    pending = (build, at)
                    log("Build queued")
                elif action == "rollback" and backup and not backup.failed:
                    rolling_back = True
                else:
                    log("Pending switch cancelled" if action == "cancel" else "No backup available")
            except queue.Empty:
                pass

            if pending and (pending[1] is None or wall >= pending[1] - WARMUP):
                build, at = pending
                pending = None
                if backup:
                    backup.stop()
                    backup = None
                candidate = Renderer(build, args, index)
                matches = 0
                deadline = at if at is not None else wall + WARMUP
                log("Checking replacement frames")

            frame = active.take(index, wall)
            if candidate:
                replacement = candidate.take(index, wall)
                matches = matches + 1 if replacement is not None else 0
                # Reject a warmup that starves a working renderer. If the
                # old worker has exited, a verified build is the way back.
                if candidate.failed or (frame is None and not active.failed):
                    candidate.stop()
                    candidate = None
                    log("Rejected replacement, retaining current build")
                # A blocked downstream pipe or system sleep can skip the
                # entire switch window. Don't fire a stale cue on resume.
                elif wall >= deadline and (matches < args.fps or wall - deadline > 1 / args.fps + 0.01):
                    candidate.stop()
                    candidate = None
                    log("Missed switch deadline, retaining current build")
                elif matches >= args.fps and (at is None or wall >= at):
                    backup = None if active.failed else active
                    active, candidate = candidate, None
                    hot_until = index + 5 * args.fps
                    frame = replacement
                    log(f"Switched at frame {index}")
            elif backup and (index < hot_until or frame is None or rolling_back):
                fallback = backup.take(index, wall)
                if backup.failed:
                    backup.stop()
                    backup = None
                    rolling_back = False
                    log("Backup unavailable")
                elif fallback is not None and rolling_back:
                    active, backup = backup, active
                    frame = fallback
                    rolling_back = False
                    hot_until = index + 5 * args.fps
                    log("Rolled back")
                elif fallback is not None and frame is None:
                    active.stop()
                    active, backup = backup, None
                    frame = fallback
                    log(f"Returned to backup at frame {index}")

            if frame is None:
                misses += 1
                if misses == 1:
                    log(f"Holding last complete frame at {index}")
            else:
                if misses:
                    log(f"Resumed after {misses} held frames")
                misses = 0
                last = frame
            sys.stdout.buffer.write(last)
            sys.stdout.buffer.flush()
            index += 1
    finally:
        for renderer in (active, candidate, backup):
            if renderer:
                renderer.stop()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    run = sub.add_parser("run", help="write continuous raw BGRA video to a pipe")
    run.add_argument("--width", type=int, default=1280)
    run.add_argument("--height", type=int, default=720)
    run.add_argument("--fps", type=int, default=24)
    run.add_argument("--start", type=float, default=0)
    run.add_argument("--schedule", type=os.path.abspath)
    run.add_argument("--fireside", action="store_true")
    sub.add_parser("queue", help="stage the current build").add_argument("--at", metavar="HH:mm[:ss]")
    sub.add_parser("cancel", help="withdraw a scheduled or warming build")
    sub.add_parser("rollback", help="return to a running backup")
    args = parser.parse_args()
    os.chdir(Path(__file__).resolve().parent)
    if args.command != "run":
        request = args.command
        if getattr(args, "at", None) is not None:
            next_time(args.at)
            request += " " + args.at
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.settimeout(3)
            client.connect(SOCKET)
            client.sendall((request + "\n").encode("ascii"))
            response = client.recv(256).decode("ascii")
            if response != "Request received":
                raise SystemExit(response or "Director did not acknowledge the request")
            print(response)
        return
    if sys.stdout.isatty():
        parser.error("pipe raw output to a video consumer or file")
    if not (64 <= args.width <= 4096 and args.width % 16 == 0 and
            64 <= args.height <= 4096 and args.height % 2 == 0 and
            1 <= args.fps <= 120 and 0 <= args.start < 2_000_000):
        parser.error("invalid dimensions, frame rate or start time")
    seed = int(os.environ.get("PIXEL_SEED", secrets.randbits(64)))
    if not 0 <= seed < 2**64:
        parser.error("invalid PIXEL_SEED")
    os.environ["PIXEL_SEED"] = str(seed)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    directory = Path(SOCKET).parent
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    info = directory.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise SystemExit("The director needs a private build/.director directory owned by this user")
    with (directory / "lock").open("a") as lock, socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as listener:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise SystemExit("A director is already running in this checkout")
        Path(SOCKET).unlink(missing_ok=True)
        listener.bind(SOCKET)
        listener.listen(4)
        try:
            with tempfile.TemporaryDirectory(dir=directory) as stage:
                commands = queue.Queue(maxsize=8)
                threading.Thread(target=control, args=(listener, commands, stage), daemon=True).start()
                broadcast(args, commands, snapshot(stage))
        finally:
            Path(SOCKET).unlink(missing_ok=True)


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, BrokenPipeError):
        # Avoid attempting another flush to a closed downstream pipe at exit.
        os.dup2(os.open(os.devnull, os.O_WRONLY), sys.stdout.fileno())
    except (ValueError, OSError) as error:
        raise SystemExit(str(error))
