"""Tests for todo.py, the to-do list a Restore leaves on Linux, kept as lib/Todo.ps1 keeps it on
Windows (tests/Todo.Tests.ps1 holds the same cases for it): here, a step run again ("I've opened
it, finish it"). Each test has state and data folders of its own."""

import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import backup  # noqa: E402
import todo  # noqa: E402


def item(code, details=None, step=None, finish=False, elevated=False):
    return {
        "code": code,
        "details": details or {},
        "text": code,
        "step": step,
        "finish": finish,
        "elevated": elevated,
    }


class StepRunAgain(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        base = Path(self.dir.name)
        env = mock.patch.dict(
            os.environ,
            {"XDG_STATE_HOME": str(base / "state"), "XDG_DATA_HOME": str(base / "share")},
        )
        env.start()
        self.addCleanup(env.stop)
        self.copy = backup.restore_root() / "Laptop"
        self.copy.mkdir(parents=True)
        (self.copy / backup.MARKER).write_text(json.dumps({"complete": True}), encoding="utf-8")
        self.waiting = item("todo-app-data-waiting", {"items": ["app-steam"]}, "app-data", True)
        self.claude = item("todo-claude", step="claude")
        todo.save_restore_todo(
            "/media/usb/Laptop.hopover.7z", self.copy, [self.waiting, self.claude]
        )

    def items(self):
        return todo.todo_state()["items"]

    def test_says_which_step_each_item_came_from_and_which_ones_finishing_reruns(self):
        self.assertEqual(
            [(i["code"], i["step"], i["finish"]) for i in self.items()],
            [("todo-app-data-waiting", "app-data", True), ("todo-claude", "claude", False)],
        )

    def test_ticks_what_the_step_left_before_and_leaves_no_more_and_keeps_the_rest(self):
        todo.save_restore_todo("/media/usb/Laptop.hopover.7z", self.copy, [], step="app-data")
        self.assertEqual(
            [(i["code"], i["done"]) for i in self.items()],
            [("todo-app-data-waiting", True), ("todo-claude", False)],
        )

    def test_ticks_only_what_the_pass_it_ran_again_left_elevated_or_not(self):
        elevated = item("todo-app-data-waiting", {"items": ["app-pf"]}, "app-data", True, True)
        path = "/media/usb/Laptop.hopover.7z"
        todo.save_restore_todo(path, self.copy, [self.waiting, self.claude, elevated])
        todo.save_restore_todo(path, self.copy, [], step="app-data")
        done = [i["done"] for i in self.items()]
        self.assertEqual(done, [True, False, False])
        todo.save_restore_todo(path, self.copy, [], step="app-data", elevated=True)
        self.assertEqual([i["done"] for i in self.items()], [True, False, True])

    def test_keeps_unticked_what_the_step_still_leaves_and_adds_what_it_leaves_anew(self):
        other = item("todo-app-data-waiting", {"items": ["app-simhub"]}, "app-data", True)
        todo.save_restore_todo(
            "/media/usb/Laptop.hopover.7z", self.copy, [self.waiting, other], step="app-data"
        )
        self.assertEqual(
            [((i["details"] or {}).get("items"), i["done"]) for i in self.items()],
            [(["app-steam"], False), (None, False), (["app-simhub"], False)],
        )


if __name__ == "__main__":
    unittest.main()
