#!/usr/bin/env python3
"""Exercise Devon through Neovim's real terminal UI using only Python's standard library."""

import argparse
from collections import deque
import errno
import fcntl
import json
import os
from pathlib import Path
import pty
import select
import shutil
import signal
import struct
import sys
import tempfile
import termios
import time


ROOT = Path(__file__).resolve().parents[1]
PASTE_ON = b"\x1b[?2004h"
TEXTLOCK = b"E565"


def set_size(fd, cols, rows):
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))


class Terminal:
    def __init__(self, nvim, directory, case, deadline):
        self.deadline = deadline
        self.status = None
        self.eof = False
        self.events = deque()
        self.last_event = None
        self.partial = b""
        self.tail = b""
        self.output_bytes = 0
        self.paste_enabled = False
        self.textlock = False
        self.version = None
        self.result = (directory / "result.jsonl").open("w+b")
        env = dict(os.environ, TERM="xterm-256color", NVIM_LOG_FILE=str(directory / "nvim.log"))
        env.update(DEVON_PTY_CASE=json.dumps(case), DEVON_PTY_RESULT=self.result.name)
        try:
            self.pid, self.fd = pty.fork()
        except BaseException:
            self.result.close()
            raise
        if self.pid == 0:
            try:
                os.chdir(ROOT)
                set_size(0, 120, 40)
                args = [nvim, "-u", "NONE", "-i", "NONE", "--noplugin", "-n"]
                fixture = "fixture_level2_pty" if case.get("level2") else "fixture_pty"
                args += ["--cmd", "set rtp^=.", "-c", f"luafile tests/{fixture}.lua"]
                os.execve(nvim, args, env)
            except BaseException as exc:
                os.write(2, f"failed to launch Neovim: {exc}\n".encode())
            finally:
                os._exit(127)
        try:
            os.set_blocking(self.fd, False)
        except BaseException:
            self.close()
            raise

    def poll(self):
        if self.status is None:
            pid, status = os.waitpid(self.pid, os.WNOHANG)
            if pid:
                self.status = os.waitstatus_to_exitcode(status)

    def drain(self, delay):
        if self.eof or not select.select([self.fd], [], [], delay)[0]:
            if self.eof:
                time.sleep(delay)
            return
        # Bound each drain so a busy TUI cannot starve the result file or deadline.
        for _ in range(8):
            try:
                chunk = os.read(self.fd, 65536)
            except BlockingIOError:
                break
            except OSError as exc:
                if exc.errno != errno.EIO:
                    raise
                chunk = b""  # Linux PTY masters report EIO when the slave closes.
            if not chunk:
                self.eof = True
                break
            self.output_bytes += len(chunk)
            sample = self.tail + chunk
            self.paste_enabled |= PASTE_ON in sample
            self.textlock |= TEXTLOCK in sample
            self.tail = sample[-2048:]

    def fail(self, message):
        raise RuntimeError(
            f"{message}\nNeovim {self.version or 'unknown'}, exit {self.status}, "
            f"{self.output_bytes} PTY bytes, last event {self.last_event!r}\n"
            f"PTY tail: {self.tail[-600:]!r}"
        )

    def await_event(self, expected):
        while True:
            records = (self.partial + self.result.read()).split(b"\n")
            self.partial = records.pop()
            for record in records:
                event = json.loads(record)
                if event["name"] == "boot":
                    self.version = event["value"]
                elif event["name"] == "failure":
                    raise RuntimeError(f"{event['value']}\nNeovim {self.version or 'unknown'}")
                else:
                    self.last_event = event
                    self.events.append(event["name"])
            self.poll()
            if self.textlock:
                self.fail("Neovim reported textlock error E565")
            if self.events:
                event = self.events.popleft()
                if event != expected:
                    self.fail(f"expected event {expected!r}, received {event!r}")
                return
            if self.eof and self.status is not None:
                if expected is None and self.status == 0:
                    return
                self.fail(f"child exited while waiting for {expected or 'clean shutdown'}")
            remaining = self.deadline - time.monotonic()
            if remaining <= 0:
                self.fail(f"timed out waiting for {expected or 'clean shutdown'}")
            self.drain(min(0.03, remaining))

    def send(self, data):
        # A paste and its commit must cross the PTY in one write, including duplicate CR.
        if os.write(self.fd, data) != len(data):
            self.fail(f"short PTY write for {data!r}")

    def wait_for_shutdown(self, duration):
        stop = time.monotonic() + duration
        while True:
            self.poll()
            if self.status is not None and self.eof:
                return True
            remaining = stop - time.monotonic()
            if remaining <= 0:
                return False
            self.drain(min(0.02, remaining))

    def close(self):
        def signal_child(sig):
            try:
                os.killpg(self.pid, sig)
            except ProcessLookupError:
                # Startup may have failed before forkpty established the session.
                if self.status is None:
                    try:
                        os.kill(self.pid, sig)
                    except ProcessLookupError:
                        pass

        try:
            if not self.wait_for_shutdown(0.1):
                signal_child(signal.SIGTERM)
                if not self.wait_for_shutdown(0.5):
                    signal_child(signal.SIGKILL)
                    if self.status is None:
                        _, status = os.waitpid(self.pid, 0)
                        self.status = os.waitstatus_to_exitcode(status)
        finally:
            os.close(self.fd)
            self.result.close()


def run_case(nvim, directory, case, deadline):
    terminal = Terminal(nvim, directory, case, deadline)
    try:
        terminal.await_event("ready")
        action = case["action"]
        if case.get("level2"):
            for step in case["steps"]:
                if isinstance(step, list):
                    set_size(terminal.fd, *step)
                else:
                    terminal.send(step.encode())
                terminal.await_event("step")
        elif action == "paste":
            while not terminal.paste_enabled:
                remaining = terminal.deadline - time.monotonic()
                if remaining <= 0 or terminal.eof:
                    terminal.fail("TUI never enabled bracketed paste")
                terminal.drain(min(0.03, remaining))
            burst = b"\x1b[200~" + case["input"].encode("utf-8") + b"\x1b[201~\r"
            terminal.send(burst + (b"\r" if case.get("duplicate_cr") else b""))
        elif action == "completion":
            terminal.send(b"\r")
            terminal.await_event("completion-dismissed")
            terminal.send(b"\r")
        elif action == "ctrl-c":
            terminal.send(b"\x03")
        elif action == "escape":
            terminal.send(b"\x1b")
        elif action in ("normal-escape", "normal-q"):
            terminal.send(b"\x1b")
            terminal.await_event("normal")
            terminal.send(b"q" if action == "normal-q" else b"\x1b")
        elif action == "chain":
            terminal.send(b"\r")
            terminal.await_event("chain-ready")
            terminal.send(b"\r")
        elif action == "close-code":
            terminal.send(b"q")
        elif action in ("native-code", "sibling"):
            follow = tuple(map(int, terminal.version.split(".")[:2])) >= (0, 13)
            terminal.send(b"qalq" + (b"q=" if follow else b"") + b"G0?x\r")
        elif action == "restore-rows":
            terminal.send(b"45Gzz]o")
            terminal.await_event("other")
            set_size(terminal.fd, 40, 12)
            terminal.await_event("single")
            set_size(terminal.fd, 120, 40)
            terminal.await_event("horizontal")
            terminal.send(b"]j")
            terminal.await_event("jobs")
        elif action == "resize":
            set_size(terminal.fd, 70, 55)
            terminal.await_event("vertical")
            set_size(terminal.fd, 40, 12)
            terminal.await_event("single")
            terminal.send(b"]d")
            terminal.await_event("detail")
            terminal.send(b"]p")
            terminal.await_event("primary")
            set_size(terminal.fd, 120, 40)
            terminal.await_event("horizontal")
        elif action == "copy-key":
            terminal.send(b"]y")
        elif action == "terminal-prompt":
            if case.get("burst"):
                terminal.send(b"\x1b[17~" + case["input"].encode("utf-8"))
            else:
                terminal.send(b"\x1b[17~")
                terminal.await_event("prompt-insert")
                terminal.send(case["input"].encode("utf-8"))
                if "normal_key" in case:
                    terminal.await_event("normal")
                    terminal.send(case["normal_key"].encode("utf-8"))
        elif action != "yank":
            terminal.fail(f"unknown test case {action!r}")
        terminal.await_event("passed")
        terminal.await_event(None)
        return terminal.version, terminal.output_bytes
    except OSError as exc:
        terminal.fail(str(exc))
    finally:
        terminal.close()


def cases():
    yield "resize and keyboard navigation", {"action": "resize"}
    yield "clipboard isolation", {"action": "yank"}
    for surface in ("float", "embedded"):
        for name, payload, separator, expected in (
            ("newlines", "a\n\nb", "\n", "a\n\nb"),
            ("newlines with edge spaces", " a\n\nb ", "\n", " a\n\nb "),
            ("default join", "a\n\nb", None, "a  b"),
            ("default join with edge spaces", " a\n\nb ", None, " a  b "),
            ("UTF-8 and duplicate CR", " 中🙂\n\n接続 ", None, " 中🙂  接続 "),
        ):
            case = {"action": "paste", "surface": surface, "input": payload, "expected": expected}
            if separator is not None:
                case["join_newlines"] = separator
            if name == "UTF-8 and duplicate CR":
                case["duplicate_cr"] = True
            yield f"{surface} paste {name}", case
        for action in ("completion", "ctrl-c", "escape", "normal-escape"):
            yield f"{surface} {action}", {"action": action, "surface": surface}
    yield "embedded normal-q", {"action": "normal-q", "surface": "embedded"}
    yield "floating prompt chaining", {"action": "chain", "surface": "float"}
    # Keep the original 22 scenarios above separate from the compatibility cases.
    yield "borrowed code recording, follow and search", {"action": "native-code"}
    yield "same-buffer ordinary window recording, follow and search", {"action": "sibling"}
    yield "explicit close on borrowed code", {"action": "close-code"}
    yield "restore selected job and viewport after collapse", {"action": "restore-rows"}
    yield "keyboard copy without clipboard access", {"action": "copy-key"}


def level2_cases():
    yield "two-pane lifecycle", {"action": "lifecycle", "level2": True, "steps": ["q"]}
    for burst in (False, True):
        yield f"preview scrolling burst={burst}", {
            "action": "follow", "level2": True, "burst": burst,
            "steps": ["\x04", "\x15", "\x04L" if burst else "L", "H", "Q"],
        }
    for name, steps, approve in (
        ("default cancel", ["\r"], False),
        ("first page approval", ["l\r"], True),
        ("last page approval", ["\x04" * 21 + "V", "l\r"], True),
        ("wording change", ["lW", "\r"], False),
        ("replacement preview", ["lR", "\r"], False),
    ):
        yield f"review {name}", {
            "action": "confirm", "level2": True, "steps": steps, "approve": approve,
        }
    yield "search and copy tree cells", {"action": "tree", "level2": True, "steps": ["/42ms\ryy"]}
    yield "shared paused log", {
        "action": "log", "level2": True,
        "steps": ["6Gzt2jP", "P", "\x1b[200~line 08\x1b[201~\r", "E", "R", "V", "Q"],
    }
    for mode in ("float", "split"):
        yield f"zoom and traverse {mode}", {
            "action": "zoom", "level2": True, "mode": mode,
            "steps": ["Z", "L", "Z", [40, 12], "C", "C", "C"],
        }


def terminal_cases():
    yield "terminal float prompt submit burst", {
        "action": "terminal-prompt",
        "surface": "float",
        "trigger": "sync",
        "burst": True,
        "default": "ab",
        "input": "hello\r",
        "expected": "abhello",
    }
    yield "terminal embedded prompt submit", {
        "action": "terminal-prompt",
        "surface": "embedded",
        "trigger": "sync",
        "default": "ab",
        "input": "hello\r",
        "expected": "abhello",
    }
    yield "terminal scheduled prompt submit", {
        "action": "terminal-prompt",
        "surface": "float",
        "trigger": "schedule",
        "input": "hello\r",
        "expected": "hello",
    }
    yield "terminal float prompt normal escape", {
        "action": "terminal-prompt",
        "surface": "float",
        "trigger": "sync",
        "esc_behavior": "normal",
        "input": "\x1b",
        "normal_key": "q",
    }
    yield "terminal float prompt cancel", {
        "action": "terminal-prompt",
        "surface": "float",
        "trigger": "sync",
        "input": "draft\x1b",
    }


def interrupt(signum, _frame):
    raise KeyboardInterrupt(signal.Signals(signum).name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--nvim", default=os.environ.get("NVIM_BIN", "nvim"))
    args = parser.parse_args()
    nvim = shutil.which(args.nvim)
    if nvim is None:
        parser.error(f"Neovim executable unavailable: {args.nvim}")
    nvim = str(Path(nvim).resolve())
    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, interrupt)
    failed = 0
    original = list(cases())
    groups = [
        ("Original", original[:22], 40),
        ("Compatibility", original[22:], 20),
        ("004", list(level2_cases()), 30),
        ("Terminal", list(terminal_cases()), 20),
    ]
    for label, group, budget in groups:
        suite_deadline = time.monotonic() + budget
        group_failed = run_group(nvim, group, suite_deadline)
        failed += group_failed
        print(f"{label} PTY scenarios: {len(group)-group_failed}/{len(group)} passed", flush=True)
    return int(failed > 0)


def run_group(nvim, group, suite_deadline):
    failed = 0
    for index, (name, case) in enumerate(group):
        if time.monotonic() >= suite_deadline:
            print(f"FAIL {name}: PTY suite deadline exhausted", file=sys.stderr)
            return failed + len(group) - index
        with tempfile.TemporaryDirectory(prefix="devon-pty-") as directory:
            try:
                deadline = min(suite_deadline, time.monotonic() + 6)
                version, output_bytes = run_case(nvim, Path(directory), case, deadline)
            except (RuntimeError, OSError, ValueError) as exc:
                print(f"FAIL {name}: {exc}", file=sys.stderr)
                failed += 1
            else:
                print(f"PASS {name} (Neovim {version}, {output_bytes} PTY bytes)", flush=True)
    return failed


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt as exc:
        print(f"PTY suite interrupted {exc}", file=sys.stderr)
        sys.exit(130)
