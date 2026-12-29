#!/usr/bin/env python3
"""extras.py: the extras of a Back up on Linux, what a fresh clone or a pull wouldn't bring back,
archived as Backup-Extras.ps1 archives it on Windows. Python 3.10+, standard library only:

    python3 linux/extras.py --dest <folder> --settings <export folder> [--list-only] [--only dev-*]
        [--include app-ssh] [--data <data folder>]

  - files-<name>: Your files, one zip relative to each selected XDG folder
  - browsers: selected profiles' bookmarks and extension lists, never the profile folders
  - wifi: only from the scan (names only) or an encrypted Backup with passwords and keys
  - dev-folder-<name>: each folder in the dev root that isn't a repo, without its build output
    and the repos inside it, which are re-cloned instead
  - dev-root-files: the files directly in the dev root
  - dev-local-files: the repos' gitignored local files (.env and friends), from the settings
    export's dev/repos.json; it holds secrets, so only an encrypted Backup that includes passwords
    and keys keeps it (SECRET_EXTRAS in linux/backup.py)
  - dev-uncommitted: each repo's uncommitted changes, as a patch and a zip of its new files
  - docker-volumes: Docker's named volumes (Docker must be running)
  - app-ssh: the ~/.ssh folder, only when --include or the Options' appData.include names it and
    appData.exclude doesn't, as a Backup that includes passwords and keys does (OPTIONAL_APP_DATA)

Dev file paths are relative to the dev root and app-ssh's to the home folder. Items are listed
in manifest.json with the fields the Windows extras write, so both restores read a Linux Backup's
extras as a Windows one's.
--list-only lists each item with what it would archive and its size, and archives nothing: the
scan before a Back up. Otherwise, --data's restore plan leaves out the items it turns off, as
Backup-Extras.ps1 does (linux/plan.py's leaves_out): a dev-* item by the dev-extras step or its
Skip key under "extras", docker-volumes by its step or each volume under "docker-volumes", and
app-ssh by git-config, which restores it on Linux, and app-data, which restores it on Windows."""

import argparse
import json
import os
import re
import socket
import stat
import sys
import tempfile
import uuid
import zipfile
from datetime import datetime
from fnmatch import fnmatchcase
from pathlib import Path
from xml.etree import ElementTree as ET

import browsers
import plan as restore_plan
from export_settings import (
    SKIP_DIRS,
    capture_options,
    children,
    docker_volume_names,
    is_repo,
    run_command,
)
from restore_linux import WIFI_NAMESPACE, XDG_FOLDERS, user_folders

# A volume with a 64-hex name is anonymous, and belongs to a throwaway container.
ANONYMOUS_VOLUME = re.compile(r"^[0-9a-f]{64}$")


def now():
    return f"{datetime.now():%Y-%m-%d %H:%M}"


class Extras:
    """The extras folder and its manifest, whose entries a rerun of some items keeps."""

    def __init__(self, destination, only=("*",), list_only=False, plan=None):
        self.dest = Path(destination)
        self.only = [p.lower() for p in only]
        self.list_only = list_only
        self.plan = plan
        self.manifest = self.dest / "manifest.json"
        self.entries = {}
        if self.manifest.is_file():
            try:
                previous = json.loads(self.manifest.read_text(encoding="utf-8-sig"))
            except ValueError:
                previous = {}
            for e in previous.get("Items") or []:
                if isinstance(e, dict) and e.get("Name"):
                    self.entries[e["Name"]] = e

    def wanted(self, name):
        return any(fnmatchcase(name.lower(), p) for p in self.only)

    def left_out(self, name, kind, restore_to):
        """True, with the item recorded as skipped, when the plan unticks it or turns its step
        off (a scan lists it all the same), as Backup-Extras.ps1's Test-LeftOut does."""
        if self.list_only or self.plan is None:
            return False
        step, windows_step = restore_plan.extras_step(name)
        if not restore_plan.leaves_out(self.plan, step, "extras", name, windows_step):
            return False
        self.save(name, kind, None, restore_to, 0, "skipped", "left out by the plan")
        return True

    def save(self, name, kind, file, restore_to, count, status, note, size=None):
        """Records an item; `size` is what a listed item would archive, and an archived one's is
        its archive's size."""
        path = self.dest / file if file else None
        if size is None:
            size = path.stat().st_size if path and path.is_file() else 0
        entry = {
            "Name": name,
            "Kind": kind,
            "File": file,
            "RestoreTo": restore_to,
            "Admin": False,
            "Files": count,
            "SizeMB": round(size / 1048576, 1),
            "Bytes": int(size),
            "Status": status,
            "Note": note,
            "Created": now(),
        }
        self.entries[name] = entry
        print(f"  {name:<34} {status:<10} {entry['SizeMB']:>8} MB  {note}")
        return entry

    def file_list(
        self, name, root, rel_paths, restore_to, note, kind="files", *, unreadable=0, size=None
    ):
        """Zips the files `rel_paths` (relative to `root`, with /), stored at those paths."""
        if not self.wanted(name) or self.left_out(name, kind, restore_to):
            return
        if unreadable:
            note = f"{unreadable} entries could not be read"
        if not rel_paths:
            return self.save(
                name,
                kind,
                None,
                restore_to,
                0,
                "FAILED" if unreadable else "skipped",
                note if unreadable else "nothing to archive",
            )
        file = f"{name}.zip"
        if self.list_only:
            if size is None:
                size = sum(
                    (Path(root) / r).stat().st_size for r in rel_paths if (Path(root) / r).is_file()
                )
            return self.save(name, kind, file, restore_to, len(rel_paths), "listed", note, size)
        archived, failed = zip_files(self.dest / file, root, rel_paths)
        status = "ok" if not (failed or unreadable) else "PARTIAL" if archived else "FAILED"
        if failed:
            note = "; ".join(filter(None, [f"{archived} of {len(rel_paths)} files archived", note]))
        return self.save(name, kind, file, restore_to, len(rel_paths), status, note)

    def folder(self, name, source, restore_to):
        """Zips the folder `source` so it extracts as <its name>/... under its parent."""
        if not self.wanted(name) or self.left_out(name, "folder", restore_to):
            return
        source = Path(source)
        if not source.is_dir():
            self.save(name, "folder", None, restore_to, 0, "skipped", "not found")
            return
        files = all_files(source)
        if not files:
            self.save(name, "folder", None, restore_to, 0, "skipped", "empty")
            return
        rel = [f.relative_to(source.parent).as_posix() for f in files]
        self.file_list(name, source.parent, rel, restore_to, "", kind="folder")

    def write(self):
        items = [self.entries[k] for k in sorted(self.entries, key=str.lower)]
        computer = socket.gethostname().split(".")[0]
        manifest = {"Computer": computer, "Updated": now(), "Items": items}
        self.manifest.write_text(
            json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
        )
        nl = "\n"
        md = f"# Hopover extras{nl}{nl}"
        md += f"Made by linux/extras.py on {computer}, last updated {manifest['Updated']}. Restored by Hopover's Restore (reads manifest.json).{nl}{nl}"
        md += (
            f"**dev-local-files.zip holds secrets (.env files).** Keep this drive private.{nl}{nl}"
        )
        md += f"| Item | Status | Files | MB | Restores to | Note |{nl}| --- | --- | --- | --- | --- | --- |{nl}"
        for i in items:
            md += f"| {i['Name']} | {i['Status']} | {i['Files']} | {i['SizeMB']} | {i['RestoreTo']} | {str(i['Note']).replace('|', '/')} |{nl}"
        (self.dest / "README.md").write_text(md, encoding="utf-8")
        return [i["Name"] for i in items if i["Status"] in ("FAILED", "PARTIAL", "NOT RUN")]


def zip_files(archive, root, rel_paths):
    """Writes the zip `archive` of `rel_paths` under `root`; returns how many were archived and
    how many couldn't be read."""
    archive.unlink(missing_ok=True)
    archived = failed = 0
    with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as z:
        for rel in rel_paths:
            try:
                z.write(Path(root) / rel, rel)
                archived += 1
            except OSError:
                failed += 1
    return archived, failed


def user_folder(ex, folder, root, excluded, roots):
    """Keep archive paths relative to the XDG folder and plan keys relative to its logical name."""
    name = f"files-{folder.lower()}"
    if not ex.wanted(name) or ex.left_out(name, "user-folder", root.as_posix()):
        return
    files = []
    subfolders = {}
    errors = []
    size = 0
    for current, dirs, names in os.walk(root, onerror=errors.append):
        here = Path(current)
        dirs[:] = sorted(
            d
            for d in dirs
            if here / d not in excluded and here / d not in roots and not (here / d).is_symlink()
        )
        if here == root:
            for child in dirs:
                key = f"{folder}/{child}"
                left_out = not ex.list_only and restore_plan.leaves_out(
                    ex.plan, "your-files", "your-files", key
                )
                subfolders[child] = {
                    "Name": child,
                    "Key": key,
                    "Files": 0,
                    "Bytes": 0,
                    "LeftOut": left_out,
                }
            dirs[:] = [d for d in dirs if not subfolders[d]["LeftOut"]]
        for filename in sorted(names):
            path = here / filename
            try:
                info = path.lstat()
            except OSError as error:
                errors.append(error)
                continue
            if not stat.S_ISREG(info.st_mode):
                continue
            rel = path.relative_to(root)
            files.append(rel.as_posix())
            size += info.st_size
            if here != root:
                sub = subfolders[rel.parts[0]]
                sub["Files"] += 1
                sub["Bytes"] += info.st_size
    entry = ex.file_list(
        name,
        root,
        files,
        root.as_posix(),
        "",
        kind="user-folder",
        unreadable=len(errors),
        size=size,
    )
    entry.update(Folder=folder, Subfolders=list(subfolders.values()))


def all_files(folder):
    """Every file under `folder`, not following links to other folders, and leaving out what
    isn't a file (an ssh agent's socket, say)."""
    found = []
    for p in sorted(children(folder)):
        if p.is_dir() and not p.is_symlink():
            found += all_files(p)
        elif p.is_file():
            found.append(p)
    return found


# The optional app-data items, which only a Backup that includes passwords and keys adds
# (`include`, as New-Backup.ps1 adds $SecretAppData): their name, folder under the home folder and
# where they restore to.
OPTIONAL_APP_DATA = (("app-ssh", ".ssh", "~/.ssh"),)


def folder_files(top, dev_root, profile_dirs):
    """The files under a folder not in git, relative to the dev root: not its build output, and
    not the repos inside it, which are re-cloned instead."""
    found = []
    stack = [Path(top)]
    while stack:
        folder = stack.pop()
        if folder.is_symlink() or folder.resolve() in profile_dirs:
            continue
        for p in sorted(children(folder)):
            if p.is_dir() and not p.is_symlink():
                if p.name in SKIP_DIRS or is_repo(p):
                    continue
                stack.append(p)
            elif p.is_file() and not p.is_symlink():
                found.append(p.relative_to(dev_root).as_posix())
    return sorted(found)


def item_tag(name):
    return re.sub(r"[^a-z0-9._-]", "-", name.lower())


def read_repos(settings_dir):
    path = Path(settings_dir) / "dev" / "repos.json"
    try:
        repos = json.loads(path.read_text(encoding="utf-8-sig"))
    except (OSError, ValueError):
        return None
    return [r for r in (repos if isinstance(repos, list) else [repos]) if isinstance(r, dict)]


def git_out(run, repo, *args):
    code, out = run(["git", "-C", str(repo), *args])
    return [line for line in out.splitlines() if line] if code == 0 else []


def uncommitted(ex, dev_root, repos, use_only, restore_to, run, profile_dirs):
    name = "dev-uncommitted"
    if not ex.wanted(name) or ex.left_out(name, "patches", restore_to):
        return
    dirty = []
    for r in repos:
        if r["Path"] in use_only:
            continue
        repo = (dev_root / r["Path"]).resolve()
        # Use the same literal exclusions for status, binary patches and new files.
        paths = [
            "--",
            ".",
            *(
                f":(exclude,literal){p.relative_to(repo).as_posix()}"
                for p in profile_dirs
                if p.is_relative_to(repo)
            ),
        ]
        if git_out(run, repo, "status", "--porcelain", *paths):
            dirty.append((r, paths))
    if not dirty:
        ex.save(name, "patches", None, restore_to, 0, "skipped", "no uncommitted changes")
        return
    file = f"{name}.zip"
    note = f"uncommitted changes in {len(dirty)} repo(s)"
    if ex.list_only:
        ex.save(name, "patches", file, restore_to, len(dirty), "listed", note, 0)
        return
    with tempfile.TemporaryDirectory(prefix="hopover-patches-") as work:
        work = Path(work)
        for r, paths in dirty:
            repo = dev_root / r["Path"]
            safe = re.sub(r"[\\/]", "__", r["Path"])
            # git writes the file itself, so line endings and binary hunks survive.
            patch = work / f"{safe}.patch"
            run(["git", "-C", str(repo), "diff", "HEAD", "--binary", f"--output={patch}", *paths])
            if patch.is_file() and patch.stat().st_size == 0:
                patch.unlink()
            new = git_out(run, repo, "ls-files", "--others", "--exclude-standard", *paths)
            new = [f for f in new if not (repo / f).is_symlink()]
            if new:
                zip_files(work / f"{safe}-untracked.zip", repo, new)
        made = sorted(p.name for p in work.iterdir())
        archived, failed = zip_files(ex.dest / file, work, made)
    status = "ok" if archived and not failed else "FAILED"
    ex.save(name, "patches", file, restore_to, len(dirty), status, f"{note}; apply with git apply")


def docker_volumes(ex, run):
    name = "docker-volumes"
    # Left out as a whole before asking Docker, as Backup-Extras.ps1 does: a stopped Docker
    # needs no attention when the plan turns the volumes off.
    if not ex.wanted(name) or ex.left_out(name, "docker", ""):
        return
    problem, vols = docker_volume_names(run)
    if problem == "missing":
        ex.save(name, "docker", None, "", 0, "skipped", "Docker is not installed")
        return
    if problem:
        note = {
            "stopped": "Docker is not running: start it, then back up again",
            "no-answer": "Docker did not answer: wait until it is running, or restart it, then back up again",
            "no-list": "Docker did not list its volumes: restart it, then back up again",
        }[problem]
        item = ex.save(name, "docker", None, "", 0, "NOT RUN", note)
        item["DockerProblem"] = problem
        return
    vols = [v for v in vols if not ANONYMOUS_VOLUME.match(v)]
    if not ex.list_only and ex.plan is not None:
        vols = [
            v
            for v in vols
            if not restore_plan.leaves_out(ex.plan, "docker-volumes", "docker-volumes", v)
        ]
    if ex.list_only:
        # Named, without sizes: Docker gives a volume's size only by reading all of it.
        ex.save(name, "docker", name, "", len(vols), "listed", f"{len(vols)} named volume(s)", 0)
        ex.entries[name]["Volumes"] = vols
        return
    folder = ex.dest / name
    folder.mkdir(parents=True, exist_ok=True)
    done, failed = 0, []
    for v in vols:
        # Restore takes every .tgz, even after an interrupted capture.
        partial = folder / f"{uuid.uuid4().hex}.part"
        try:
            code, _ = run(
                [
                    "docker",
                    "run",
                    "--rm",
                    "-v",
                    f"{v}:/data:ro",
                    "-v",
                    f"{folder}:/backup",
                    "alpine",
                    "tar",
                    "czf",
                    f"/backup/{partial.name}",
                    "-C",
                    "/data",
                    ".",
                ]
            )
            if code == 0 and partial.is_file():
                partial.replace(folder / f"{v}.tgz")
                done += 1
            else:
                failed.append(v)
        finally:
            partial.unlink(missing_ok=True)
    note = f"{done} of {len(vols)} named volumes" + (
        f"; failed: {', '.join(failed)}" if failed else ""
    )
    size = sum(p.stat().st_size for p in folder.iterdir() if p.is_file())
    ex.save(name, "docker", name, "", done, "PARTIAL" if failed else "ok", note, size)


def wifi_profile(run, uuid, name):
    """Read a selected personal profile as the current user. Only ask for its PSK."""
    target = ["connection", "show", "uuid", uuid]
    fields = (
        "connection.id,802-11-wireless.ssid,802-11-wireless.mode,"
        "802-11-wireless.hidden,802-11-wireless-security.key-mgmt"
    )
    code, output = run(["nmcli", "-t", "-m", "multiline", "-e", "no", "-f", fields, *target])
    if code:
        return None
    settings = dict(line.split(":", 1) for line in output.splitlines() if ":" in line)
    if settings.get("connection.id") != name or settings.get("802-11-wireless.mode") not in (
        "",
        "infrastructure",
    ):
        return None
    ssid = settings.get("802-11-wireless.ssid", "")
    if not ssid or len(ssid.encode()) > 32:
        return None
    if settings.get("802-11-wireless.hidden") not in ("yes", "no"):
        return None
    hidden = settings["802-11-wireless.hidden"] == "yes"
    # An open network has no security setting. Never turn an unknown method into open.
    method = settings.get("802-11-wireless-security.key-mgmt")
    authentication = {None: "open", "wpa-psk": "WPA2PSK", "sae": "WPA3SAE", "owe": "OWE"}.get(
        method
    )
    if not authentication:
        return None
    key = ""
    if method in ("wpa-psk", "sae"):
        code, output = run(
            ["nmcli", "--show-secrets", "-e", "no", "-g", "802-11-wireless-security.psk", *target]
        )
        key = output.removesuffix("\n")
        raw = method == "wpa-psk" and bool(re.fullmatch(r"[0-9a-fA-F]{64}", key))
        if code or not key or key == "<hidden>":
            return None
        if method == "wpa-psk" and not (raw or 8 <= len(key.encode()) <= 63):
            return None
    if re.search(r"[\x00-\x1f]", name + ssid + key):
        return None
    root = ET.Element("WLANProfile", xmlns=WIFI_NAMESPACE)
    ET.SubElement(root, "name").text = name
    config = ET.SubElement(root, "SSIDConfig")
    network = ET.SubElement(config, "SSID")
    ET.SubElement(network, "hex").text = ssid.encode().hex().upper()
    ET.SubElement(network, "name").text = ssid
    ET.SubElement(config, "nonBroadcast").text = str(hidden).lower()
    ET.SubElement(root, "connectionType").text = "ESS"
    ET.SubElement(root, "connectionMode").text = "auto"
    security = ET.SubElement(ET.SubElement(root, "MSM"), "security")
    auth = ET.SubElement(security, "authEncryption")
    ET.SubElement(auth, "authentication").text = authentication
    encryption = "AES" if method else "none"
    ET.SubElement(auth, "encryption").text = encryption
    ET.SubElement(auth, "useOneX").text = "false"
    if key:
        shared = ET.SubElement(security, "sharedKey")
        ET.SubElement(shared, "keyType").text = "networkKey" if raw else "passPhrase"
        ET.SubElement(shared, "protected").text = "false"
        ET.SubElement(shared, "keyMaterial").text = key
    details = {"Security": authentication, "Encryption": encryption, "Hidden": hidden}
    return details, ET.tostring(root, encoding="utf-8", xml_declaration=True)


def wifi_networks(ex, run):
    code, output = run(["nmcli", "-t", "-f", "UUID,TYPE,NAME", "connection", "show"])
    if code:
        if code != 127:
            ex.save("wifi", "wifi", None, "", 0, "FAILED", "could not list saved networks")
        return
    networks = []
    failed = 0
    archive = ex.dest / "wifi.zip"
    for line in output.splitlines():
        fields = line.split(":", 2)
        if len(fields) != 3 or fields[1] not in ("wifi", "802-11-wireless"):
            continue
        name = re.sub(r"\\([:\\])", r"\1", fields[2])
        if ex.list_only:
            networks.append({"Name": name})
        elif not restore_plan.leaves_out(ex.plan, "wifi", "wifi", name):
            profile = wifi_profile(run, fields[0], name)
            if profile is None:
                failed += 1
                continue
            filename = f"network-{len(networks)}.xml"
            details, xml = profile
            with zipfile.ZipFile(archive, "a" if networks else "w") as z:
                z.writestr(filename, xml)
            networks.append({"Name": name, "File": filename, "LeftOut": False, **details})
    if failed:
        status = "PARTIAL" if networks else "FAILED"
        note = f"{failed} unsupported or unreadable Wi-Fi profiles"
    else:
        status = "listed" if ex.list_only else "ok"
        note = ""
    if networks or failed:
        entry = ex.save(
            "wifi", "wifi", archive.name if networks else None, "", len(networks), status, note
        )
        entry["Networks"] = networks


def backup_extras(
    destination,
    dev_root,
    settings_dir,
    home=None,
    include=(),
    exclude=(),
    list_only=False,
    only=("*",),
    use_only=(),
    plan=None,
    run=run_command,
    wifi=False,
):
    """Archives the extras into `destination` and writes its manifest.json and README.md, with
    the optional items `include` names (wildcards) from `home`, but none `exclude` names (the
    Options' appData.include and appData.exclude). What the restore plan `plan` turns off is left
    out. Returns the names of the items that need attention (failed, partly archived or not
    run)."""
    dest = Path(destination)
    dest.mkdir(parents=True, exist_ok=True)
    ex = Extras(dest, only, list_only, plan)
    dev_root = Path(dev_root)
    use_only = [str(u).replace("\\", "/") for u in use_only]
    print(f"Backing up to {dest}")
    home = Path(home) if home else Path.home()
    user_files = any(ex.wanted(f"files-{name.lower()}") for name in XDG_FOLDERS)
    errors = []
    discovered = list(browsers.profiles(home, errors))
    profile_dirs = {p.path.resolve() for p in discovered}

    def inside_profile(path):
        resolved = path.resolve()
        return any(resolved.is_relative_to(profile) for profile in profile_dirs)

    if ex.wanted("browsers") and not ex.left_out("browsers", "browsers", ""):
        browsers.capture(ex, discovered, errors)
    if wifi and ex.wanted("wifi") and not any(fnmatchcase("wifi", p.lower()) for p in exclude):
        if not ex.left_out("wifi", "wifi", ""):
            wifi_networks(ex, run)
    if user_files:
        # An XDG assignment must not turn application profiles or keys into ordinary
        # files. Reserve the real locations even when a private directory is a link.
        private = (
            ".ssh",
            ".gnupg",
            ".config",
            ".mozilla",
            "snap/firefox/common/.mozilla",
            ".var/app",
            ".local/share/keyrings",
        )
        excluded = {dev_root.resolve(), dest.resolve(), *((home / d).resolve() for d in private)}
        # An unticked profile can still be located under an XDG folder.
        excluded.update(profile_dirs)
        if home == Path.home():
            for variable, subdir in (("XDG_CONFIG_HOME", ""), ("XDG_DATA_HOME", "keyrings")):
                base = Path(os.environ.get(variable, ""))
                if base.is_absolute():
                    excluded.add((base / subdir).resolve())
        folders = user_folders(home, capture=True)
        # Only directories we actually handle can claim files inside another XDG folder.
        roots = {}
        for folder, root in folders.items():
            if root.is_symlink() or not root.is_dir():
                continue
            path = root.resolve()
            if not any(path.is_relative_to(p) for p in excluded):
                roots.setdefault(path, folder)
        for root, folder in roots.items():
            user_folder(ex, folder, root, excluded, roots)
    for name, folder, restore_to in OPTIONAL_APP_DATA:
        wanted = any(fnmatchcase(name, p.lower()) for p in include)  # names are lowercase
        if wanted and not any(fnmatchcase(name, p.lower()) for p in exclude if p):
            ex.folder(name, home / folder, restore_to)
    if dev_root.is_dir() and not inside_profile(dev_root):
        restore_to = dev_root.as_posix().rstrip("/") + "/"
        for top in sorted(p for p in children(dev_root) if p.is_dir() and not is_repo(p)):
            ex.file_list(
                f"dev-folder-{item_tag(top.name)}",
                dev_root,
                folder_files(top, dev_root, profile_dirs),
                restore_to,
                "folder not in git",
            )
        loose = sorted(p.name for p in dev_root.iterdir() if p.is_file() and not p.is_symlink())
        ex.file_list(
            "dev-root-files", dev_root, loose, restore_to, "files directly in the dev root"
        )
        repos = read_repos(settings_dir)
        if repos is None:
            print(
                f"  {Path(settings_dir) / 'dev' / 'repos.json'} missing; run the settings export first."
            )
        else:
            repos = [r for r in repos if not inside_profile(dev_root / r["Path"])]
            if not any(fnmatchcase("dev-local-files", p.lower()) for p in exclude):
                local = [
                    f"{r['Path']}/{f.rstrip('/')}"
                    for r in repos
                    for f in r.get("LocalFiles") or []
                    if (dev_root / r["Path"] / f.rstrip("/")).is_file()
                    and not inside_profile(dev_root / r["Path"] / f.rstrip("/"))
                ]
                ex.file_list(
                    "dev-local-files",
                    dev_root,
                    local,
                    restore_to,
                    "gitignored .env/.dev.vars/settings.local.json etc. (contains secrets)",
                )
            uncommitted(ex, dev_root, repos, use_only, restore_to, run, profile_dirs)
    docker_volumes(ex, run)
    return ex.write()


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    p.add_argument("--dest", required=True, help="the extras folder to write")
    p.add_argument("--settings", required=True, help="the settings export, for dev/repos.json")
    p.add_argument(
        "--dev-root", help="the folder of your git checkouts (default: the linux.devRoot option)"
    )
    p.add_argument(
        "--data",
        help="the data folder whose config.json is read under the Options, and whose restore plan"
        " leaves out what it turns off (but for --list-only)",
    )
    p.add_argument(
        "--list-only", action="store_true", help="list each item and its size; archive nothing"
    )
    p.add_argument(
        "--include",
        action="append",
        help="an optional item to add, such as app-ssh, which holds keys (repeatable)",
    )
    p.add_argument(
        "--only", action="append", help="only the items matching this wildcard (repeatable)"
    )
    args = p.parse_args(argv)
    opts = capture_options(args.data, args.dev_root)
    bad = backup_extras(
        args.dest,
        dev_root=opts.dev_root,
        settings_dir=args.settings,
        list_only=args.list_only,
        include=(args.include or []) + opts.app_include,
        exclude=opts.app_exclude,
        only=args.only or ["*"],
        use_only=opts.use_only,
        plan=restore_plan.load_plan(args.data) if args.data else None,
    )
    if bad:
        print(f"Needs attention: {', '.join(bad)}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
