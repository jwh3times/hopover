"""The to-do list a Restore leaves on Linux, as lib/Todo.ps1 keeps it on Windows: what only the
user can do, kept in ~/.local/state/hopover/todo.json so the page shows it every time Hopover
opens, until each item is ticked. It also names the Backup's unpacked copy, which holds the
Backup's files unencrypted, passwords and keys included: the copy is kept so steps can run again,
and deleted on "I'm done" or when the last item is ticked.

    { "backup": { "name", "path" }, "restored": "<UTC time>", "copy": "<folder>" | null,
      "copyBytes": n, "items": [ { "id", "code", "details", "done", "step", "elevated", "finish" } ] }

An item's code names a message in the page's string table, and its details fill it in. step is
the restore step that left it, elevated whether that step ran with administrator rights, and
finish whether running the step again finishes it ("I've opened it, finish it" on the page), as in
lib/Todo.ps1. restore_linux.py leaves none of them yet, so they are None and False here.
restore_linux.py --todo-file writes the items; restore_job.py gathers them here.
"""

import contextlib
import hashlib
import json
import os
import shutil
from pathlib import Path

import backup
import jobs


def todo_path():
    return jobs.hopover_home() / "todo.json"


def todo_id(code, details):
    """An item's id: the same for the same thing to do, so a second Restore keeps what was
    ticked. It comes from the code and the details, key by key in order, never from any wording;
    lib/Todo.ps1's Get-TodoId makes it the same way."""
    parts = [code]
    for name in sorted((details or {}), key=str.lower):
        value = details[name]
        values = value if isinstance(value, list) else ([] if value is None else [value])
        parts.append(f"{name}=" + "\x1f".join(_text(v) for v in values))
    digest = hashlib.sha256("\x1e".join(parts).encode("utf-8")).hexdigest()
    return digest[:12]


def _text(value):
    """A value as PowerShell turns it into a string, for ids that match lib/Todo.ps1's."""
    if isinstance(value, bool):
        return "True" if value else "False"
    return str(value)


def read_todo():
    try:
        todo = json.loads(todo_path().read_text(encoding="utf-8-sig"))
    except (OSError, ValueError):
        return None
    return todo if isinstance(todo, dict) else None


def write_todo(todo):
    jobs.ensure_home()
    path = todo_path()
    tmp = path.with_name(path.name + ".tmp")
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(todo, f, indent=2, ensure_ascii=False)
    os.replace(tmp, path)


def folder_bytes(folder):
    """The size of a folder's files, in bytes."""
    total = 0
    for root, _, files in os.walk(folder):
        for f in files:
            with contextlib.suppress(OSError):
                total += os.lstat(os.path.join(root, f)).st_size
    return total


def is_unpacked_copy(folder):
    """Is `folder` a copy Hopover unpacked, inside its restore folder? Only such a folder is ever
    deleted."""
    if not folder or not (Path(folder) / backup.MARKER).is_file():
        return False
    root = os.path.realpath(backup.restore_root())
    full = os.path.realpath(folder)
    return full.startswith(root + os.sep)


def open_copy(path):
    """Validate the recorded copy before exposing its plan or restoring without a password."""
    folder = backup.unpack_folder(path)
    record = read_todo() or {}
    if record.get("copy") != str(folder) or not is_unpacked_copy(folder) or folder.is_symlink():
        return None
    parts = (backup.MARKER, "data", "extras", "data/restore-plan.json", "extras/manifest.json")
    if any((folder / part).is_symlink() for part in parts):
        return None
    marker = backup.read_marker(folder)
    if not marker or marker.get("complete") is not True or marker.get("from") != path:
        return None
    return folder if (folder / "data").is_dir() else None


def _item(item_id, item, done):
    """An item as the list keeps it. One from before the step fields has a None step."""
    return {
        "id": item_id,
        "code": item.get("code"),
        "details": item.get("details") or {},
        "done": done,
        "step": item.get("step") or None,
        "elevated": bool(item.get("elevated")),
        "finish": bool(item.get("finish")),
    }


def save_restore_todo(backup_path, copy, items, step=None, elevated=False):
    """The to-do list of a Restore of `backup_path` from the unpacked copy `copy`. `items` are the
    restore's items ({ code, details, text }); one listed twice is kept once. An item already on
    the list keeps its tick. With `items` None only the same Backup keeps its items: a Restore records
    its copy as soon as it's unpacked, so a Restore that ends early still leaves it for I'm done.
    With `step`, only that step ran again, in one pass (with administrator rights when
    `elevated`): the other items stay as they were, and those that step left in that pass and
    leaves no more are ticked. The list names one copy: an earlier Restore's
    copy of another Backup is deleted here, since nothing would ever delete it otherwise."""
    old = read_todo()
    before = {str(i.get("id")): bool(i.get("done")) for i in (old or {}).get("items") or []}
    if (
        old
        and old.get("copy")
        and copy
        and old["copy"] != str(copy)
        and is_unpacked_copy(old["copy"])
    ):
        shutil.rmtree(old["copy"], ignore_errors=True)
    fresh = [i for i in items or [] if isinstance(i, dict) and i.get("code")]
    new = {todo_id(i["code"], i.get("details") or {}) for i in fresh}
    listed = []
    seen = set()
    same_backup = old and (old.get("backup") or {}).get("path") == str(backup_path)
    if ((items is None and same_backup) or step) and old:
        for i in old.get("items") or []:
            if not i.get("id"):
                continue
            item_id = str(i["id"])
            done = bool(i.get("done"))
            # The step ran again and left this no more: done.
            same_pass = bool(i.get("elevated")) == bool(elevated)
            if step and i.get("step") == step and same_pass and item_id not in new:
                done = True
            seen.add(item_id)
            listed.append(_item(item_id, i, done))
    for i in fresh:
        item_id = todo_id(i["code"], i.get("details") or {})
        if item_id in seen:
            continue
        seen.add(item_id)
        listed.append(_item(item_id, i, before.get(item_id, False)))
    todo = {
        "backup": {"name": backup.backup_name(backup_path), "path": str(backup_path)},
        "restored": jobs.now_utc(),
        "copy": str(copy) if copy and Path(copy).is_dir() else None,
        "copyBytes": folder_bytes(copy) if copy else 0,
        "items": listed,
    }
    write_todo(todo)
    return todo


def remove_restore_copy():
    """Deletes the unpacked copy the list names, when it is one Hopover made, and records that it's
    gone. Returns None when it went (or there was none), else why it couldn't."""
    todo = read_todo()
    if not todo or not todo.get("copy"):
        return None
    copy = str(todo["copy"])
    if is_unpacked_copy(copy):
        shutil.rmtree(copy, ignore_errors=True)
        if os.path.exists(copy):
            return f"Couldn't delete all of {copy}."
    elif os.path.exists(copy):
        # Not Hopover's to delete: forget it, and leave it alone.
        todo["copy"] = None
        write_todo(todo)
        return f"{copy} wasn't unpacked by Hopover, so Hopover leaves it alone."
    todo["copy"] = None
    todo["copyBytes"] = 0
    write_todo(todo)
    return None


def set_todo_item(item_id, done, keep_copy=False):
    """Ticks (or unticks) one item. Ticking the last one deletes the unpacked copy, unless
    keep_copy (a Restore is running from it; I'm done deletes it later). False when the list has
    no such item."""
    todo = read_todo()
    if not todo:
        return False
    item = next((i for i in todo.get("items") or [] if str(i.get("id")) == item_id), None)
    if not item:
        return False
    item["done"] = bool(done)
    write_todo(todo)
    if not keep_copy and all(i.get("done") for i in todo.get("items") or []):
        remove_restore_copy()
    return True


def todo_state():
    """The list as the page shows it, or None once there is nothing left to show: every item
    ticked and the copy gone. The copy is None once it's gone, whoever deleted it."""
    todo = read_todo()
    if not todo:
        return None
    copy = None
    if todo.get("copy") and is_unpacked_copy(todo["copy"]):
        copy = {"path": str(todo["copy"]), "bytes": int(todo.get("copyBytes") or 0)}
    items = [
        {
            "id": str(i.get("id")),
            "code": i.get("code"),
            "details": i.get("details"),
            "done": bool(i.get("done")),
            "step": i.get("step") or None,
            "finish": bool(i.get("finish")),
        }
        for i in todo.get("items") or []
    ]
    if not copy and all(i["done"] for i in items):
        return None
    return {
        "backup": todo.get("backup"),
        "restored": todo.get("restored"),
        "copy": copy,
        "items": items,
    }
