"""plan.py: the restore plan (restore-plan.json) on Linux, as lib/Plan.ps1 keeps it on Windows: a
scan's catalog of every item the Linux restore (restore_linux.py) would put back, step by step and
with its size where the scan says it, the groups (catalog/groups.json) found in it and their state,
turning a group off or on in the plan's own keys, and what a Back up leaves out because the plan
turns it off. Hopover's page on Linux (hopover_server.py) serves it to Back up's "What to back up"
and Customize; backup_job.py and extras.py read what it leaves out.

    import plan
    catalog = plan.scan_catalog(scan_folder, data / "restore-plan.json")
    p = plan.set_plan_group(plan.read_plan(catalog["planText"]), catalog, "games", off=True)

A plan has three lists of keys: SkipSteps (the Windows restore's steps turned off), LinuxSkipSteps
(the Linux restore's) and Skip (items unticked, by the item list each belongs to). The item lists
and keys are the ones restore_linux.py's ctx.planned reads, and Restore.ps1's Test-Planned: change
them together. A Linux catalog lists the Linux restore's steps, so it turns a group off in the
Windows steps as a whole, as lib/Plan.ps1 turns it off in the Linux steps as a whole.

Standard library only, Python 3.10+.
"""

import json
import platform
import socket
from pathlib import Path

import backup
import restore_linux

PLAN_NOTE = (
    "Written by Hopover. Restore.ps1 skips the steps in SkipSteps and the items in Skip (by group), "
    "restore_linux.py the steps in LinuxSkipSteps and the same items; everything else is restored, "
    "and a Back up leaves out only some of what they skip. A synced folder is left out unless Include names it."
)


# ---------------------------------------------------------------------------
# The plan, and the groups in it
# ---------------------------------------------------------------------------
def to_plan(value):
    """A plan with its three lists of keys always there, its steps in lowercase, and its other keys
    (Note, Updated) kept, as lib/Plan.ps1's ConvertTo-Plan makes it."""
    out = dict(value) if isinstance(value, dict) else {}
    for k in ("SkipSteps", "LinuxSkipSteps"):
        steps = out.get(k) if isinstance(out.get(k), list) else []
        out[k] = [str(s).lower() for s in steps if s]
    skip = out.get("Skip") if isinstance(out.get("Skip"), dict) else {}
    out["Skip"] = {
        str(g): [str(k) for k in (keys if isinstance(keys, list) else [keys]) if k is not None]
        for g, keys in skip.items()
    }
    # Include: the items that start off (a synced folder) which the user ticked, by list as in
    # Skip. It is kept only once the plan has it.
    if "Include" in out:
        include = out["Include"] if isinstance(out["Include"], dict) else {}
        out["Include"] = {
            str(g): [str(k) for k in (keys if isinstance(keys, list) else [keys]) if k is not None]
            for g, keys in include.items()
        }
    return out


def read_plan(text):
    """The plan restore-plan.json's text holds; none, or text that isn't a plan, restores
    everything."""
    try:
        value = json.loads(text) if text else {}
    except ValueError:
        value = {}
    return to_plan(value)


def plan_text(path):
    """A plan file's text, or None when there is none."""
    try:
        return Path(path).read_text(encoding="utf-8-sig")
    except OSError:
        return None


def _skips(p, list_id, key):
    return str(key).lower() in {k.lower() for k in p["Skip"].get(list_id, [])}


def includes(p, list_id, key):
    """Whether the plan ticks an item that starts off: a synced folder, which comes back when the
    user signs in. lib/Plan.ps1's Test-PlanIncludes."""
    return str(key).lower() in {k.lower() for k in (p.get("Include") or {}).get(list_id, [])}


def group_parts(catalog, group):
    """What a group holds in a Linux catalog: the Linux restore's steps it owns (`linux`), the
    Windows restore's (`windows`, as a whole, since this catalog doesn't list them), and each item
    that is its own (`all`), as {step, list, key, size}; `items` are those not in a step it owns.
    A step that also holds another group's items can't be turned off for this group: its own
    items are unticked one by one instead. So is an item the Windows restore puts back in a step
    of another group (`windowsStep`, as app-ssh in app-data), since turning this group's steps
    off wouldn't leave it out of a Back up."""
    foreign = set()
    mine = []
    windows = [s for s in group.get("windows") or [] if s]
    for st in catalog.get("steps") or []:
        for lst in st.get("groups") or []:
            for i in lst.get("items") or []:
                owner = i.get("group") or st.get("group")
                if owner != st.get("group"):
                    foreign.add(st["name"])
                if owner == group["id"]:
                    mine.append(
                        {
                            "step": st["name"],
                            "list": lst["id"],
                            "key": str(i["key"]),
                            "size": i.get("size"),
                            "elsewhere": bool(i.get("windowsStep"))
                            and i["windowsStep"] not in windows,
                            "synced": bool(i.get("synced")),
                        }
                    )
    linux = [s for s in group.get("linux") or [] if s and s not in foreign]
    return {
        "linux": linux,
        "windows": windows,
        "items": [p for p in mine if p["step"] not in linux or p["elsewhere"]],
        "all": mine,
    }


def plan_groups(catalog, p):
    """Each group of catalog/groups.json in a catalog: found (it holds an item), its items and
    their total size, and its state in the plan: on, off, or some (partly unticked)."""
    p = to_plan(p)
    out = []
    for g in restore_linux.load_groups():
        parts = group_parts(catalog, g)
        # A synced folder the plan doesn't include is left out as it starts, so it counts neither
        # toward the group's size nor as a choice that makes the group partly on.
        found = bool(parts["all"])
        parts["all"] = [
            x for x in parts["all"] if not x["synced"] or includes(p, x["list"], x["key"])
        ]
        parts["items"] = [x for x in parts["items"] if x in parts["all"]]
        # A folder's archive or scan total already includes its immediate children.
        size = sum(
            int(x["size"])
            for x in parts["all"]
            if x["size"] is not None and (x["list"] != "your-files" or x["synced"])
        )
        off_steps = len([s for s in parts["windows"] if s in p["SkipSteps"]]) + len(
            [s for s in parts["linux"] if s in p["LinuxSkipSteps"]]
        )
        steps = len(parts["windows"]) + len(parts["linux"])

        def is_off(x):
            return x["step"] in p["LinuxSkipSteps"] or _skips(p, x["list"], x["key"])

        off_items = len([x for x in parts["all"] if is_off(x)])
        if off_steps == 0 and off_items == 0:
            state = "on"
        elif off_steps == steps and not [x for x in parts["items"] if not is_off(x)]:
            state = "off"
        else:
            state = "some"
        out.append(
            {
                "id": str(g["id"]),
                "found": found,
                "state": state,
                "items": len(parts["all"]),
                "size": size,
                "steps": list(g.get("linux") or []),
            }
        )
    return out


def set_plan_group(p, catalog, group_id, off):
    """The plan with a group turned off (`off`) or back on, in the plan's own keys: the steps it
    owns in SkipSteps and LinuxSkipSteps, and its items in other groups' steps in Skip. Turning it
    on takes out exactly those, so another group's choices stay as they were."""
    g = next((x for x in restore_linux.load_groups() if x.get("id") == group_id), None)
    if g is None:
        raise ValueError(f"Unknown group: {group_id}")
    p = to_plan(p)
    parts = group_parts(catalog, g)
    for key, owned in (("SkipSteps", parts["windows"]), ("LinuxSkipSteps", parts["linux"])):
        kept = [s for s in p[key] if s not in owned]
        p[key] = sorted(set(kept + (owned if off else [])))
    for list_id in dict.fromkeys(x["list"] for x in parts["items"]):
        keys = [x["key"] for x in parts["items"] if x["list"] == list_id]
        lowered = {k.lower() for k in keys}
        kept = [k for k in p["Skip"].get(list_id, []) if k and k.lower() not in lowered]
        new = sorted(set(kept + (keys if off else [])), key=str.lower)
        if new:
            p["Skip"][list_id] = new
        else:
            p["Skip"].pop(list_id, None)
    return p


def extras_step(name):
    """The Linux restore step that puts an extras item back, which the plan can turn off as a
    whole, and the Windows restore's step for it when that is another (None when it is the same):
    lib/Plan.ps1's Get-ExtrasStep from Linux' side."""
    if name.startswith("dev-"):
        return "dev-extras", None
    if name == "docker-volumes":
        return "docker-volumes", None
    if name.startswith("files-"):
        return "your-files", None
    if name == "wifi":
        return "wifi", None
    if name == "browsers":
        return "browsers", None
    # app-ssh: restore_linux.py's git-config step puts ~/.ssh back; Restore.ps1's app-data.
    return "git-config", "app-data"


def leaves_out(p, step, list_id="", key="", windows_step=None):
    """Whether a Back up on Linux leaves something out because the plan turns it off: an item the
    plan unticks (`list_id` and `key`, as in Skip), or anything of a Linux restore step off for
    every restore that has it. The Windows restore puts the same item back in `windows_step` (by
    default the step of the same name); while that step is on there, the item stays in. lib/
    Plan.ps1's Test-PlanLeavesOut is the same rule from Windows' side, with the item's Linux step
    (its -LinuxStep, as app-ssh's git-config)."""
    p = to_plan(p)
    if list_id and key and _skips(p, list_id, key):
        return True
    if step not in p["LinuxSkipSteps"]:
        return False
    other = windows_step or step
    on_windows = any(other in (g.get("windows") or []) for g in restore_linux.load_groups())
    return not on_windows or other in p["SkipSteps"]


def backup_estimate(manifest, plan, with_keys):
    """Bytes before compression for the extras this Backup keeps, as Get-BackupEstimate on Windows."""
    total = 0
    for item in manifest["Items"]:
        if item["Status"] not in ("listed", "ok", "PARTIAL"):
            continue
        name = item["Name"]
        if not with_keys and name in backup.SECRET_EXTRAS:
            continue
        step, windows_step = extras_step(name)
        if leaves_out(plan, step, "extras", name, windows_step):
            continue
        size = item["Bytes"]
        for part in item.get("Subfolders") or item.get("Profiles") or []:
            if not part.get("LeftOut") and leaves_out(plan, step, step, part["Key"]):
                size -= part["Bytes"]
        total += size
    return total


def load_plan(data):
    """The plan a data folder holds (restore-plan.json), or an empty one."""
    return read_plan(plan_text(Path(data) / "restore-plan.json"))


def save_plan_text(path, text):
    """Writes the plan's text and reads it back: a write that "succeeded" but can't be parsed is
    worse than an error. Returns the text saved."""
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text.rstrip() + "\n", encoding="utf-8", newline="\n")
    saved = path.read_text(encoding="utf-8")
    json.loads(saved)
    return saved


# ---------------------------------------------------------------------------
# A scan's catalog: every step of the Linux restore with its items
# ---------------------------------------------------------------------------
def new_item(key, label=None, detail="", size=None, group=None):
    i = {
        "key": key,
        "label": label or key,
        "detail": detail,
        "status": "",
        "view": "",
        "viewKind": "",
        "size": size,
    }
    if group:
        i["group"] = group
    return i


def new_list(list_id, title, items, note=""):
    return {"id": list_id, "title": title, "note": note, "items": [i for i in items if i]}


def _load(path):
    try:
        return json.loads(Path(path).read_text(encoding="utf-8-sig"))
    except (OSError, ValueError):
        return None


def _archive(folder, entry):
    extras = folder / "extras"
    filename = entry.get("File")
    if not isinstance(filename, str) or Path(filename).name != filename:
        return None
    path = extras / filename
    if path.suffix.lower() == ".zip" and not path.is_symlink() and path.is_file():
        return path
    return None


def archive_path(folder, name):
    """Look up a viewable zip in this Backup's own manifest."""
    for entry in _Scan(folder, opened=True).entries():
        if entry["Name"] == name:
            return _archive(folder, entry)
    return None


class _Scan:
    """What a scan folder holds, as linux/scan.py writes it: data/apps.json, the settings export
    under data/settings, and the extras listed in extras/manifest.json."""

    def __init__(self, folder, opened=False):
        self.opened = opened
        self.folder = Path(folder)
        self.data = self.folder / "data"
        self.settings = self.data / "settings"
        self.manifest = _load(self.folder / "extras" / "manifest.json") or {}

    def file_item(self, rel, dst=""):
        """One config file of the settings export; its key is its path under settings/, and the
        page views it by its path in the data folder (GET /api/file)."""
        f = self.settings / rel
        try:
            redacted = "<redacted" in f.read_text(encoding="utf-8", errors="replace")
        except OSError:
            redacted = False
        detail = f"-> {dst}" if dst else ""
        if redacted:
            detail += "  (has <redacted> values to fill in)"
        item = new_item(rel, detail=detail.strip(), size=f.stat().st_size)
        item["view"] = f"settings/{rel}"
        item["viewKind"] = "file"
        return item

    def files(self, rel, dst, names=None):
        """Named files in a settings folder, or (no names) every file under it."""
        src = self.settings / rel
        if names is not None:
            return [
                self.file_item(f"{rel}/{n}", f"{dst}/{n}") for n in names if (src / n).is_file()
            ]
        if not src.is_dir():
            return []
        return [
            self.file_item(
                f.relative_to(self.settings).as_posix(), f"{dst}/{f.relative_to(src).as_posix()}"
            )
            for f in sorted(src.rglob("*"))
            if f.is_file()
        ]

    def entries(self):
        for entry in self.manifest.get("Items") or []:
            name = entry.get("Name")
            if not name or not entry.get("File"):
                continue
            if entry.get("Status") not in ("ok", "PARTIAL", "listed"):
                continue
            if self.opened:
                if entry["Status"] == "listed":
                    continue
                if extras_step(name)[0] == "git-config" and name != "app-ssh":
                    continue
                if name.startswith(("files-", "dev-")) or name == "app-ssh":
                    if not _archive(self.folder, entry):
                        continue
            yield entry

    def extras(self, step):
        """The extras items the Linux restore's `step` puts back (extras_step), listed by the scan
        (nothing archived): their size is what they would archive."""
        out = []
        for i in self.entries():
            name = i["Name"]
            if extras_step(name)[0] != step:
                continue
            to = str(i.get("RestoreTo") or "")
            detail = f"{i.get('Files', 0)} file(s)" + (f" -> {to}" if to else "")
            if i.get("Note"):
                detail += f"; {i['Note']}"
            size = i.get("Bytes")
            if size is None:
                size = int(float(i.get("SizeMB") or 0) * 1048576)
            item = new_item(name, label=i.get("Folder"), detail=detail, size=int(size))
            if self.opened and _archive(self.folder, i):
                item.update(view=name, viewKind="archive")
            if extras_step(name)[1]:
                item["windowsStep"] = extras_step(name)[1]
            out.append(item)
        return out


def _backup_apps(scan):
    linux = restore_linux.load_options(scan.data).get("linux") or {}
    sources = restore_linux.backup_sources(scan.data, linux)
    groups = [
        new_list("winget", "Windows apps", [new_item(k) for k, src in sources if src == "winget"]),
        new_list(
            "choco",
            "Chocolatey",
            [new_item(k.removeprefix("choco:")) for k, src in sources if src == "choco"],
        ),
        new_list(
            "linux-packages",
            "Linux apps",
            [new_item(k, detail=src) for k, src in sources if src not in ("winget", "choco")],
        ),
    ]
    return {"groups": groups}


def _backup_folders(scan):
    groups = [new_list("extras", "Folders", scan.extras("your-files"))]
    for entry in scan.entries():
        if entry["Name"].startswith("files-"):
            # The shared plan matches keys without case. Show names that share a
            # switch together so turning one off never silently turns off a sibling.
            items = {}
            for sub in entry.get("Subfolders") or []:
                key = sub.get("Key")
                if not key or sub.get("LeftOut"):
                    continue
                item = items.get(key.lower())
                if item is None:
                    items[key.lower()] = new_item(key, size=sub.get("Bytes"))
                else:
                    item["label"] += f", {key}"
                    item["size"] = (item["size"] or 0) + (sub.get("Bytes") or 0)
            groups.append(
                new_list("your-files", f"Folders in {entry.get('Folder')}", items.values())
            )
    return {"groups": groups}


def _backup_choices(scan, step, label, field, key):
    items = [
        new_item(item[key])
        for entry in scan.entries()
        if entry["Name"] == step
        for item in entry.get(field) or []
        if item.get(key) and not item.get("LeftOut")
    ]
    return {"groups": [new_list(step, label, items)]}


def _printers(scan):
    printers = _load(scan.settings / "windows/printers.json") or []
    if isinstance(printers, dict):
        printers = [printers]
    return {
        "groups": [
            new_list(
                "printers", "Printers", [new_item(p["name"]) for p in printers if p.get("name")]
            )
        ]
    }


def _apps(scan):
    items = []
    for app in (_load(scan.data / "apps.json") or {}).get("apps") or []:
        source = next((k for k in app if k != "catalogKey"), None)
        if not source:
            continue
        ident = str(app[source])
        items.append(new_item(str(app.get("catalogKey") or ident), detail=f"{source}: {ident}"))
    items.sort(key=lambda i: i["label"].lower())
    return {"groups": [new_list("linux-packages", "Apps", items)]}


def _env_user(scan):
    exported = _load(scan.settings / "windows" / "env-user.json") or {}
    items = [
        new_item(str(n), detail="secret: kept only in a Backup with passwords and keys")
        for n in exported.get("SecretNames") or []
        if n
    ]
    return {"groups": [new_list("env-user", "Secret variables", items)]}


def _dev_packages(scan):
    p = _load(scan.settings / "dev" / "packages.json") or {}
    pairs = (
        ("npm", "Npm", "npm global packages"),
        ("dotnet", "Dotnet", ".NET global tools"),
        ("go", "Go", "Go tools"),
        ("cargo", "Cargo", "Cargo crates"),
        ("uv", "Uv", "uv tools"),
        ("psmodules", "PowerShell", "PowerShell modules"),
    )
    return {
        "groups": [
            new_list(list_id, title, [new_item(str(n)) for n in p.get(key) or [] if n])
            for list_id, key, title in pairs
        ]
    }


def _git_config(scan):
    # Saved without the leading dot; restored as ~/.gitconfig and ~/.gitignore_global.
    files = [
        scan.file_item(f"dev/{n}", f"~/.{n}")
        for n in ("gitconfig", "gitignore_global")
        if (scan.settings / "dev" / n).is_file()
    ]
    ssh = scan.extras("git-config")
    return {
        "groups": [new_list("files", "Config files", files), new_list("extras", "SSH keys", ssh)]
    }


def _repos(scan, dev_root):
    data = _load(scan.settings / "dev" / "repos.json")
    repos = data if isinstance(data, list) else [data] if isinstance(data, dict) else []
    items = []
    for r in repos:
        if not isinstance(r, dict) or not r.get("Path"):
            continue
        url = r.get("Url")
        detail = (
            f"{url}{' (' + r['Branch'] + ')' if r.get('Branch') else ''}"
            if url
            else "no remote; not cloned"
        )
        items.append(new_item(str(r["Path"]), detail=detail))
    return {"groups": [new_list("repos", f"Repos cloned into {dev_root}", items)]}


def _vscode(scan):
    user = "~/.config/Code/User"
    files = (
        scan.files("vscode", user, ["settings.json", "keybindings.json", "mcp.json", "tasks.json"])
        + scan.files("vscode/snippets", f"{user}/snippets")
        + scan.files("vscode/prompts", f"{user}/prompts")
    )
    try:
        listed = (scan.settings / "vscode" / "extensions.txt").read_text(encoding="utf-8-sig")
    except OSError:
        listed = ""
    ext = [new_item(e.strip()) for e in listed.splitlines() if e.strip()]
    return {
        "groups": [
            new_list("files", "Config files", files),
            new_list("vscode-extensions", "Extensions", ext),
        ],
        # restore_linux.py's step_vscode picks the editor the new PC has.
        "note": "Restored into the settings of the VS Code the new PC has: Code, Insiders,"
        " VSCodium or Code - OSS.",
    }


def _claude(scan):
    c = "~/.claude"
    files = scan.files("claude", c, ["CLAUDE.md", "settings.json", "keybindings.json"])
    for d in ("hooks", "themes", "agents", "commands"):
        files += scan.files(f"claude/{d}", f"{c}/{d}")
    mem_root = scan.settings / "claude" / "memory"
    mem = []
    if mem_root.is_dir():
        for proj in sorted(p for p in mem_root.iterdir() if p.is_dir()):
            mem += scan.files(f"claude/memory/{proj.name}", f"{c}/projects/{proj.name}/memory")
    mcp = _load(scan.settings / "claude" / "mcp-servers.json") or {}
    servers = [new_item(str(n)) for n in (mcp.get("user") or {}) if n]
    return {
        "groups": [
            new_list("files", "Config files", files),
            new_list("files", "Memory", mem),
            new_list("mcp", "User MCP servers", servers),
        ],
        "note": "Skills, plugins and sign-in are done by hand.",
    }


def _codex(scan):
    src = scan.settings / "codex"
    names = (
        sorted(p.name for p in src.iterdir() if p.is_file() and p.name != "skills.md")
        if src.is_dir()
        else []
    )
    files = scan.files("codex", "~/.codex", names) + scan.files("codex/rules", "~/.codex/rules")
    return {"groups": [new_list("files", "Config files", files)]}


def _docker_volumes(scan):
    if scan.opened:
        items = [
            new_item(p.stem, size=p.stat().st_size)
            for p in restore_linux.volume_archives(scan.folder / "extras")
        ]
    else:
        entry = next(
            (i for i in scan.manifest.get("Items") or [] if i.get("Name") == "docker-volumes"), {}
        )
        items = [new_item(str(v)) for v in entry.get("Volumes") or [] if v]
    note = "Needs Docker running on the new PC." if items else "No named Docker volumes found."
    return {"groups": [new_list("docker-volumes", "Volumes", items)], "note": note}


def scan_catalog(scan_folder, plan_path, dev_root="~/dev", computer=None, opened=False):
    """Customize over a scan or the copy of an open Backup. Both have data and extras
    folders. Only the copy has archives to view and a plan of its own."""
    scan = _Scan(scan_folder, opened)
    builders = {
        "packages": lambda: _backup_apps(scan) if opened else _apps(scan),
        "env-user": lambda: _env_user(scan),
        "dev-packages": lambda: _dev_packages(scan),
        "git-config": lambda: _git_config(scan),
        "repos": lambda: _repos(scan, dev_root),
        "your-files": lambda: _backup_folders(scan),
        "wifi": lambda: _backup_choices(scan, "wifi", "Networks", "Networks", "Name"),
        "browsers": lambda: _backup_choices(
            scan, "browsers", "Browser profiles", "Profiles", "Key"
        ),
        "printers": lambda: _printers(scan),
        "dev-extras": lambda: {
            "groups": [new_list("extras", "Archives", scan.extras("dev-extras"))]
        },
        "vscode": lambda: _vscode(scan),
        "claude": lambda: _claude(scan),
        "codex": lambda: _codex(scan),
        "docker-volumes": lambda: _docker_volumes(scan),
    }
    steps = []
    for name, text in restore_linux.STEPS:
        try:
            info = builders[name]() if name in builders else {"note": "This step has no item list."}
        except (OSError, ValueError, TypeError, AttributeError) as e:
            info = {"note": f"Couldn't list this step: {e}"}
        steps.append(
            {
                "name": name,
                "admin": False,
                "text": text,
                "group": restore_linux.step_group(name),
                "note": info.get("note", ""),
                "whole": False,
                "views": [],
                "groups": [g for g in info.get("groups") or [] if g["items"]],
            }
        )
    man = scan.manifest
    text = plan_text(plan_path)
    computer = computer or socket.gethostname().split(".")[0]
    catalog = {
        "meta": {
            "computer": computer,
            "exportedFrom": computer,
            "exported": man.get("Updated"),
            "isAdmin": False,
            "shell": f"Python {platform.python_version()}",
            "repo": str(scan.data),
            "migrationRoot": str(scan.folder),
            "migrationUp": True,
            "extrasUpdated": man.get("Updated"),
            "extrasCount": len(man.get("Items") or []),
            "planFile": "restore-plan.json",
        },
        "planText": text,
        "steps": steps,
        "reports": [],
    }
    catalog["groups"] = plan_groups(catalog, read_plan(text))
    return catalog
