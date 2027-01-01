"""Tests for linux/extras.py, the extras of a Back up on Linux (#33): the dev root's folders not in
git, its loose files, the repos' gitignored local files and uncommitted changes, and Docker's named
volumes, archived with a manifest.json as Backup-Extras.ps1 archives them on Windows. Each test
builds a scratch dev root with real git repos and answers Docker through a stand-in. Standard
library only, like the module:

    python3 -m unittest discover -s linux/tests
"""

import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import extras  # noqa: E402
from export_settings import NO_ANSWER  # noqa: E402


def git_env(home):
    env = dict(os.environ)
    env.update(
        HOME=str(home),
        XDG_CONFIG_HOME=str(Path(home) / ".config"),
        GIT_CONFIG_NOSYSTEM="1",
        GIT_AUTHOR_NAME="Test",
        GIT_AUTHOR_EMAIL="test@example.invalid",
        GIT_COMMITTER_NAME="Test",
        GIT_COMMITTER_EMAIL="test@example.invalid",
    )
    env.pop("GIT_CONFIG_GLOBAL", None)
    return env


class Machine:
    """A scratch dev root, the settings export's dev/repos.json beside it, and a stand-in for
    Docker: git runs for real; `docker` answers from `volumes` while `docker_up`, and its
    `docker run` writes the volume's archive where the real one would."""

    def __init__(self, test):
        # TemporaryDirectory retries read-only Git objects on Windows and reports cleanup errors.
        scratch = tempfile.TemporaryDirectory(prefix="hopover-extras-")
        test.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.dev = self.root / "dev"
        self.settings = self.root / "data" / "settings"
        self.dest = self.root / "extras"
        self.dev.mkdir()
        self.repos = []
        self.docker_up = False
        self.volumes = []
        self.docker_runs = []
        self.docker_fails = {}  # a docker command -> the exit code it gives instead of its answer
        self.home = self.root / "home"
        self.home.mkdir()

    def file(self, rel, text="x\n"):
        p = self.dev / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text, encoding="utf-8", newline="\n")
        return p

    def git(self, repo, *args):
        subprocess.run(
            ["git", *args],
            cwd=repo,
            check=True,
            capture_output=True,
            env=git_env(self.root),
            timeout=60,
        )

    def repo(self, rel, local_files=()):
        path = self.dev / rel
        path.mkdir(parents=True)
        self.git(path, "init", "-q", "-b", "main")
        (path / "README.md").write_text("hi\n", encoding="utf-8", newline="\n")
        self.git(path, "add", "-A")
        self.git(path, "commit", "-q", "-m", "first")
        self.repos.append(
            {"Path": rel, "Url": "", "Branch": "main", "LocalFiles": list(local_files)}
        )
        return path

    def run(self, args):
        if args[0] == "git":
            r = subprocess.run(
                args, capture_output=True, text=True, env=git_env(self.root), timeout=60
            )
            return r.returncode, r.stdout
        if args[0] != "docker":
            return 127, ""
        if not self.docker_up:
            return 1, ""
        if args[1] in self.docker_fails:
            return self.docker_fails[args[1]], ""
        if args[1] == "info":
            return 0, "27.3.1\n"
        if args[1:3] == ["volume", "ls"]:
            return 0, "".join(f"{v}\n" for v in self.volumes)
        if args[1] == "run":
            self.docker_runs.append(args)
            backup = next(a for a in args if a.endswith(":/backup")).rsplit(":", 1)[0]
            name = args[-4].rsplit("/", 1)[-1]
            Path(backup, name).write_bytes(b"volume")
            return 0, ""
        return 1, ""

    def backup(self, **kw):
        if self.repos:
            (self.settings / "dev").mkdir(parents=True, exist_ok=True)
            (self.settings / "dev" / "repos.json").write_text(
                json.dumps(self.repos), encoding="utf-8"
            )
        return extras.backup_extras(
            self.dest,
            dev_root=self.dev,
            settings_dir=self.settings,
            home=self.home,
            run=self.run,
            **kw,
        )

    def items(self):
        manifest = json.loads((self.dest / "manifest.json").read_text(encoding="utf-8"))
        return {i["Name"]: i for i in manifest["Items"]}

    def zipped(self, name):
        with zipfile.ZipFile(self.dest / f"{name}.zip") as z:
            return sorted(n for n in z.namelist() if not n.endswith("/"))


class YourFiles(unittest.TestCase):
    def test_list_only_counts_subfolders_even_when_the_saved_plan_skips_them(self):
        m = Machine(self)
        taxes = m.home / "Documents/Taxes"
        taxes.mkdir(parents=True)
        (taxes / "receipt").write_bytes(b"12345")
        plan = {"Skip": {"your-files": ["Documents/Taxes"]}}
        m.backup(only=["files-*"], list_only=True, plan=plan)
        (child,) = m.items()["files-documents"]["Subfolders"]
        self.assertEqual(child["Key"], "Documents/Taxes")
        self.assertFalse(child["LeftOut"])
        self.assertEqual(child["Bytes"], 5)

    def test_firefox_profiles_stay_private_when_browser_capture_is_off(self):
        m = Machine(self)
        ini = m.home / ".config/mozilla/firefox/profiles.ini"
        ini.parent.mkdir(parents=True)
        roots = [m.home / "Documents", m.dev / "Work"]
        for root in roots:
            (root / "profile").mkdir(parents=True)
            (root / "profile/cookies.sqlite").write_bytes(b"private")
            (root / "letter").write_bytes(b"keep")
        ini.write_text(
            "".join(
                f"[Profile{i}]\nName=Work\nIsRelative=0\nPath={root / 'profile'}\n"
                for i, root in enumerate(roots)
            ),
            encoding="utf-8",
        )
        m.backup(only=["files-*", "dev-*"])
        self.assertEqual(m.zipped("files-documents"), ["letter"])
        self.assertEqual(m.zipped("dev-folder-work"), ["Work/letter"])

    def test_custom_xdg_profiles_and_keyrings_stay_out_of_documents(self):
        m = Machine(self)
        docs = m.home / "Documents"
        config = docs / "config"
        data = docs / "data"
        (config / "chromium/Default").mkdir(parents=True)
        (config / "chromium/Default/Cookies").write_bytes(b"session")
        (data / "keyrings").mkdir(parents=True)
        (data / "keyrings/login.keyring").write_bytes(b"private")
        (docs / "letter").write_bytes(b"keep")
        with patch.dict(
            os.environ,
            HOME=str(m.home),
            USERPROFILE=str(m.home),
            XDG_CONFIG_HOME=str(config),
            XDG_DATA_HOME=str(data),
        ):
            m.backup(only=["files-*"])
        self.assertEqual(m.zipped("files-documents"), ["letter"])

    @unittest.skipUnless(os.name == "posix", "Linux symbolic links")
    def test_xdg_aliases_never_capture_ssh_or_browser_state_as_personal_files(self):
        m = Machine(self)
        docs = m.home / "Documents"
        (docs / "keys").mkdir(parents=True)
        (docs / "keys/private").write_bytes(b"secret")
        (m.home / ".ssh").symlink_to(docs / "keys")
        (docs / "Photos").mkdir()
        (docs / "Photos/image").write_bytes(b"keep")
        (m.home / "Pictures").symlink_to(docs / "Photos")
        config = m.home / ".config"
        (config / "chromium/Default").mkdir(parents=True)
        (config / "chromium/Default/Cookies").write_bytes(b"session")
        (config / "user-dirs.dirs").write_text('XDG_MUSIC_DIR="$HOME/.config"\n')
        m.backup(only=["files-*"])
        self.assertEqual(m.zipped("files-documents"), ["Photos/image"])
        self.assertFalse((m.dest / "files-music.zip").exists())

    def test_nested_xdg_folder_cannot_bypass_its_own_exclusion(self):
        m = Machine(self)
        (m.home / ".config").mkdir()
        (m.home / ".config/user-dirs.dirs").write_text(
            'XDG_PICTURES_DIR="$HOME/Documents/Photos"\n'
        )
        docs = m.home / "Documents"
        (docs / "Photos").mkdir(parents=True)
        (docs / "Photos/private").write_bytes(b"omit")
        (docs / "record").write_bytes(b"keep")
        m.backup(only=["files-*"], plan={"Skip": {"extras": ["files-pictures"]}})
        self.assertEqual(m.zipped("files-documents"), ["record"])
        self.assertFalse((m.dest / "files-pictures.zip").exists())

    @unittest.skipUnless(os.name == "posix", "Linux links and named pipes")
    def test_xdg_walk_stays_inside_selected_files(self):
        m = Machine(self)
        docs = m.home / "Documents"
        nested = docs / "notes"
        nested.mkdir(parents=True)
        m.dev = nested / "dev"
        m.file("repo/.env")
        (nested / "keep").write_bytes(b"mine")
        (m.home / ".ssh").mkdir()
        key = m.home / ".ssh/key"
        key.write_bytes(b"private")
        (docs / "linked").symlink_to(key)
        (nested / "linked").symlink_to(key)
        (nested / "cycle").symlink_to(docs)
        (m.home / "Pictures").symlink_to(key.parent)
        os.mkfifo(nested / "pipe")
        m.backup(only=["files-*"])
        self.assertEqual(m.zipped("files-documents"), ["notes/keep"])
        self.assertFalse((m.dest / "files-pictures.zip").exists())


class DevFolders(unittest.TestCase):
    def test_registered_profiles_stay_out_of_dev_folders_patches_and_untracked_files(self):
        m = Machine(self)
        repo = m.repo("project")
        m.file("project/Profile/tracked", "original")
        m.git(repo, "add", "Profile/tracked")
        m.git(repo, "commit", "-qm", "original")
        m.file("project/Profile/tracked", "PRIVATE")
        m.file("project/Profile/logins.json", "PRIVATE")
        m.file("project/notes", "keep")
        m.file("Work/Profile/cookies.sqlite", "PRIVATE")
        m.file("Work/notes", "keep")
        ini = m.home / ".mozilla/firefox/profiles.ini"
        ini.parent.mkdir(parents=True)
        ini.write_text(
            "".join(
                f"[Profile{i}]\nName=Test{i}\nIsRelative=0\nPath={m.dev / folder / 'Profile'}\n"
                for i, folder in enumerate(("Work", "project"))
            ),
            encoding="utf-8",
        )
        m.backup(only=["dev-*"])
        self.assertEqual(m.zipped("dev-folder-work"), ["Work/notes"])
        self.assertEqual(m.zipped("dev-uncommitted"), ["project-untracked.zip"])
        with (
            zipfile.ZipFile(m.dest / "dev-uncommitted.zip") as z,
            z.open("project-untracked.zip") as inner,
            zipfile.ZipFile(inner) as files,
        ):
            self.assertEqual(files.namelist(), ["notes"])

    def test_archives_a_folder_not_in_git_without_build_output_or_nested_repos(self):
        m = Machine(self)
        m.file("notes/plan.txt", "a plan\n")
        m.file("notes/drafts/idea.md")
        m.file("notes/node_modules/pkg/index.js")
        m.repo("notes/lib")
        m.backup()
        item = m.items()["dev-folder-notes"]
        self.assertEqual(item["Status"], "ok")
        self.assertEqual(item["Kind"], "files")
        self.assertEqual(item["Files"], 2)
        self.assertEqual(item["File"], "dev-folder-notes.zip")
        self.assertEqual(item["RestoreTo"], m.dev.as_posix() + "/")
        self.assertEqual(m.zipped("dev-folder-notes"), ["notes/drafts/idea.md", "notes/plan.txt"])

    @unittest.skipUnless(
        os.name == "posix" and hasattr(os, "geteuid") and os.geteuid() != 0,
        "needs a folder its user can't read: POSIX, not root",
    )
    def test_carries_on_past_a_folder_it_cannot_read(self):
        m = Machine(self)
        m.file("notes/plan.txt")
        locked = m.dev / "notes" / "locked"
        locked.mkdir()
        top = m.dev / "sealed"
        top.mkdir()
        for p in (locked, top):
            p.chmod(0)
            self.addCleanup(p.chmod, 0o755)
        m.backup()
        self.assertEqual(m.zipped("dev-folder-notes"), ["notes/plan.txt"])

    def test_leaves_out_a_folder_that_is_a_repo(self):
        m = Machine(self)
        m.repo("app")
        m.backup()
        self.assertNotIn("dev-folder-app", m.items())

    def test_names_a_folder_item_in_lowercase_with_odd_characters_replaced(self):
        m = Machine(self)
        m.file("My Stuff/a.txt")
        m.backup()
        self.assertIn("dev-folder-my-stuff", m.items())

    def test_archives_the_loose_files_in_the_dev_root(self):
        m = Machine(self)
        m.file("todo.txt")
        m.file(".tool-versions")
        m.backup()
        self.assertEqual(m.items()["dev-root-files"]["Status"], "ok")
        self.assertEqual(m.zipped("dev-root-files"), [".tool-versions", "todo.txt"])


class LocalFiles(unittest.TestCase):
    def test_archives_each_repos_gitignored_local_files_that_exist(self):
        m = Machine(self)
        app = m.repo("group/app", local_files=[".env", "gone.local.json", "config/"])
        (app / ".env").write_text("KEY=1\n", encoding="utf-8")
        m.backup()
        item = m.items()["dev-local-files"]
        self.assertEqual(item["Status"], "ok")
        self.assertEqual(item["Files"], 1)
        self.assertEqual(m.zipped("dev-local-files"), ["group/app/.env"])

    def test_leaves_out_local_files_and_patches_without_the_settings_export(self):
        m = Machine(self)
        m.backup()
        self.assertNotIn("dev-local-files", m.items())
        self.assertNotIn("dev-uncommitted", m.items())


class Uncommitted(unittest.TestCase):
    def test_saves_each_dirty_repos_changes_as_a_patch_and_its_new_files(self):
        m = Machine(self)
        app = m.repo("group/app")
        (app / "README.md").write_text("changed\n", encoding="utf-8", newline="\n")
        (app / "new.txt").write_text("new\n", encoding="utf-8", newline="\n")
        m.repo("clean")
        m.backup()
        item = m.items()["dev-uncommitted"]
        self.assertEqual(item["Status"], "ok")
        self.assertEqual(item["Files"], 1)
        self.assertEqual(
            m.zipped("dev-uncommitted"), ["group__app-untracked.zip", "group__app.patch"]
        )
        with zipfile.ZipFile(m.dest / "dev-uncommitted.zip") as z:
            patch = z.read("group__app.patch").decode()
            self.assertIn("+changed", patch)
            inner = m.root / "inner.zip"
            inner.write_bytes(z.read("group__app-untracked.zip"))
        with zipfile.ZipFile(inner) as u:
            self.assertEqual(u.namelist(), ["new.txt"])

    def test_skips_use_only_repos_and_says_when_nothing_is_uncommitted(self):
        m = Machine(self)
        up = m.repo("tools/upstream")
        (up / "README.md").write_text("changed\n", encoding="utf-8")
        m.backup(use_only=["tools/upstream"])
        item = m.items()["dev-uncommitted"]
        self.assertEqual(item["Status"], "skipped")
        self.assertEqual(item["Note"], "no uncommitted changes")
        self.assertFalse((m.dest / "dev-uncommitted.zip").exists())


class SshKeys(unittest.TestCase):
    """app-ssh, the .ssh folder: an optional item, which only a Backup that includes passwords and
    keys adds (`include`), as New-Backup.ps1 adds $SecretAppData to Backup-Extras.ps1."""

    def ssh(self, m):
        for name in ("id_ed25519", "id_ed25519.pub", "config", "known_hosts"):
            p = m.home / ".ssh" / name
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(name + "\n", encoding="utf-8", newline="\n")

    def test_archives_the_ssh_folder_when_included(self):
        m = Machine(self)
        self.ssh(m)
        m.backup(include=["app-ssh"])
        item = m.items()["app-ssh"]
        self.assertEqual(item["Status"], "ok")
        self.assertEqual(item["Kind"], "folder")
        self.assertEqual(item["File"], "app-ssh.zip")
        self.assertEqual(item["Files"], 4)
        self.assertEqual(item["RestoreTo"], "~/.ssh")
        self.assertEqual(
            m.zipped("app-ssh"),
            [".ssh/config", ".ssh/id_ed25519", ".ssh/id_ed25519.pub", ".ssh/known_hosts"],
        )

    def test_leaves_it_out_unless_included(self):
        m = Machine(self)
        self.ssh(m)
        m.backup()
        self.assertNotIn("app-ssh", m.items())
        self.assertFalse((m.dest / "app-ssh.zip").exists())

    def test_offers_the_optional_items_lib_backup_ps1_adds_with_passwords_and_keys(self):
        ps1 = (Path(__file__).resolve().parents[2] / "lib" / "Backup.ps1").read_text(
            encoding="utf-8"
        )
        listed = re.search(r"^\$SecretAppData = @\(([^)]*)\)", ps1, re.M).group(1)
        self.assertEqual(
            sorted(re.findall(r"'([^']+)'", listed)),
            sorted(name for name, _, _ in extras.OPTIONAL_APP_DATA),
        )

    def test_says_when_the_ssh_folder_is_empty(self):
        m = Machine(self)
        (m.home / ".ssh").mkdir()
        m.backup(include=["app-ssh"])
        self.assertEqual(m.items()["app-ssh"]["Status"], "skipped")
        self.assertEqual(m.items()["app-ssh"]["Note"], "empty")
        self.assertFalse((m.dest / "app-ssh.zip").exists())

    def test_says_when_there_is_no_ssh_folder(self):
        m = Machine(self)
        m.backup(include=["app-*"])
        self.assertEqual(m.items()["app-ssh"]["Status"], "skipped")
        self.assertEqual(m.items()["app-ssh"]["Note"], "not found")

    def test_lists_it_with_its_size_in_a_scan(self):
        m = Machine(self)
        self.ssh(m)
        m.backup(include=["app-ssh"], list_only=True)
        item = m.items()["app-ssh"]
        self.assertEqual(item["Status"], "listed")
        self.assertEqual(
            item["Bytes"],
            sum(len(n) + 1 for n in ("id_ed25519", "id_ed25519.pub", "config", "known_hosts")),
        )
        self.assertFalse((m.dest / "app-ssh.zip").exists())


class DockerVolumes(unittest.TestCase):
    def test_only_a_missing_docker_command_is_skipped_without_a_warning(self):
        for error in (
            FileNotFoundError(),
            PermissionError(),
            subprocess.TimeoutExpired("docker", 1),
            1,
            127,
        ):
            for listing in (True, False):
                with self.subTest(error=error, listing=listing):
                    m = Machine(self)
                    m.run = extras.run_command
                    result = (
                        {"return_value": subprocess.CompletedProcess([], error, "")}
                        if isinstance(error, int)
                        else {"side_effect": error}
                    )
                    with patch.object(subprocess, "run", **result):
                        bad = m.backup(only=("docker-volumes",), list_only=listing)
                    item = m.items()["docker-volumes"]
                    if isinstance(error, FileNotFoundError):
                        self.assertEqual(bad, [])
                        self.assertEqual(item["Status"], "skipped")
                        self.assertIn("not installed", item["Note"])
                    else:
                        self.assertEqual(bad, ["docker-volumes"])
                        self.assertEqual(item["Status"], "NOT RUN")

    def test_archives_each_named_volume_and_skips_anonymous_ones(self):
        m = Machine(self)
        m.docker_up = True
        m.volumes = ["pgdata", "a" * 64]
        m.backup()
        item = m.items()["docker-volumes"]
        self.assertEqual(item["Status"], "ok")
        self.assertEqual(item["Files"], 1)
        self.assertEqual(item["File"], "docker-volumes")
        self.assertEqual(
            sorted(p.name for p in (m.dest / "docker-volumes").iterdir()), ["pgdata.tgz"]
        )
        self.assertIn("pgdata:/data:ro", m.docker_runs[0])

    def test_a_failed_volume_leaves_only_the_complete_archives(self):
        m = Machine(self)
        m.docker_up = True
        m.volumes = ["ok", "broken"]
        run = m.run

        def failing(args):
            result = run(args)  # writes even the archive that fails
            return (1, "") if "broken:/data:ro" in args else result

        m.run = failing
        self.assertEqual(m.backup(), ["docker-volumes"])
        item = m.items()["docker-volumes"]
        self.assertEqual(item["Status"], "PARTIAL")
        self.assertIn("failed: broken", item["Note"])
        self.assertEqual([p.name for p in (m.dest / "docker-volumes").iterdir()], ["ok.tgz"])

    def test_says_docker_is_not_running(self):
        m = Machine(self)
        m.backup()
        self.assertEqual(m.items()["docker-volumes"]["Status"], "NOT RUN")

    def test_says_the_volumes_were_not_saved_when_docker_gives_no_answer_or_no_list(self):
        # Not "0 named volumes", ok: the Backup would say it is whole.
        for command, code, says in (
            ("info", NO_ANSWER, "did not answer"),
            ("volume", NO_ANSWER, "did not list its volumes"),
            ("volume", 1, "did not list its volumes"),
        ):
            for list_only in (True, False):
                with self.subTest(command=command, code=code, list_only=list_only):
                    m = Machine(self)
                    m.docker_up = True
                    m.volumes = ["pgdata"]
                    m.docker_fails = {command: code}
                    self.assertEqual(m.backup(list_only=list_only), ["docker-volumes"])
                    item = m.items()["docker-volumes"]
                    self.assertEqual(item["Status"], "NOT RUN")
                    self.assertIn(says, item["Note"])
                    self.assertEqual(m.docker_runs, [])


class Scan(unittest.TestCase):
    def test_lists_what_each_item_would_archive_with_its_size_and_archives_nothing(self):
        m = Machine(self)
        m.file("notes/plan.txt", "12345\n")
        m.file("todo.txt", "abc\n")
        m.docker_up = True
        m.volumes = ["pgdata"]
        m.backup(list_only=True)
        items = m.items()
        self.assertEqual(items["dev-folder-notes"]["Status"], "listed")
        self.assertEqual(items["dev-folder-notes"]["Bytes"], 6)
        self.assertEqual(items["dev-folder-notes"]["File"], "dev-folder-notes.zip")
        self.assertEqual(items["dev-root-files"]["Bytes"], 4)
        self.assertEqual(items["docker-volumes"]["Status"], "listed")
        self.assertEqual(items["docker-volumes"]["Volumes"], ["pgdata"])
        self.assertEqual(sorted(p.name for p in m.dest.iterdir()), ["README.md", "manifest.json"])
        self.assertEqual(m.docker_runs, [])


class Plan(unittest.TestCase):
    """What the restore plan turns off isn't archived, since no restore would put it back
    (plan.leaves_out), as Backup-Extras.ps1 leaves it out on Windows; a scan still lists it."""

    def plan(self, **p):
        return {"SkipSteps": [], "LinuxSkipSteps": [], "Skip": {}, **p}

    def test_leaves_out_an_item_the_plan_unticks(self):
        m = Machine(self)
        m.file("notes/plan.txt")
        m.file("photos/cat.txt")
        m.backup(plan=self.plan(Skip={"extras": ["dev-folder-photos"]}))
        items = m.items()
        self.assertEqual(items["dev-folder-notes"]["Status"], "ok")
        self.assertEqual(items["dev-folder-photos"]["Status"], "skipped")
        self.assertEqual(items["dev-folder-photos"]["Note"], "left out by the plan")
        self.assertFalse((m.dest / "dev-folder-photos.zip").exists())

    def test_leaves_out_a_step_off_on_both_restores_and_keeps_one_still_on_for_windows(self):
        m = Machine(self)
        m.file("notes/plan.txt")
        m.backup(plan=self.plan(LinuxSkipSteps=["dev-extras"]))
        self.assertEqual(m.items()["dev-folder-notes"]["Status"], "ok")
        m.backup(plan=self.plan(LinuxSkipSteps=["dev-extras"], SkipSteps=["dev-extras"]))
        self.assertEqual(m.items()["dev-folder-notes"]["Status"], "skipped")

    def test_leaves_out_the_ssh_keys_with_git_config_here_and_app_data_on_windows(self):
        m = Machine(self)
        SshKeys().ssh(m)
        m.backup(
            include=["app-ssh"],
            plan=self.plan(LinuxSkipSteps=["git-config"], SkipSteps=["app-data"]),
        )
        self.assertEqual(m.items()["app-ssh"]["Note"], "left out by the plan")
        m.backup(include=["app-ssh"], plan=self.plan(LinuxSkipSteps=["git-config"]))
        self.assertEqual(m.items()["app-ssh"]["Status"], "ok")

    def test_leaves_out_the_docker_volumes_the_plan_unticks(self):
        m = Machine(self)
        m.docker_up = True
        m.volumes = ["pgdata", "cache"]
        m.backup(plan=self.plan(Skip={"docker-volumes": ["cache"]}))
        self.assertEqual(
            sorted(p.name for p in (m.dest / "docker-volumes").iterdir()), ["pgdata.tgz"]
        )

    def test_leaves_out_the_docker_volumes_step_off_without_asking_a_stopped_docker(self):
        m = Machine(self)
        off = self.plan(LinuxSkipSteps=["docker-volumes"], SkipSteps=["docker-volumes"])
        self.assertEqual(m.backup(plan=off), [])
        self.assertEqual(m.items()["docker-volumes"]["Note"], "left out by the plan")

    def test_leaves_out_the_repos_uncommitted_changes_the_plan_unticks(self):
        m = Machine(self)
        app = m.repo("app")
        (app / "README.md").write_text("changed\n", encoding="utf-8", newline="\n")
        m.backup(plan=self.plan(Skip={"extras": ["dev-uncommitted"]}))
        self.assertEqual(m.items()["dev-uncommitted"]["Note"], "left out by the plan")
        self.assertFalse((m.dest / "dev-uncommitted.zip").exists())

    def test_a_scan_lists_what_the_plan_turns_off(self):
        m = Machine(self)
        m.file("photos/cat.txt")
        m.backup(list_only=True, plan=self.plan(Skip={"extras": ["dev-folder-photos"]}))
        self.assertEqual(m.items()["dev-folder-photos"]["Status"], "listed")

    def test_adds_an_optional_item_include_names_unless_exclude_names_it_too(self):
        m = Machine(self)
        SshKeys().ssh(m)
        m.backup(include=["app-ssh"], exclude=["app-s*"])
        self.assertNotIn("app-ssh", m.items())
        m.backup(include=["app-*"])
        self.assertEqual(m.items()["app-ssh"]["Status"], "ok")


class Manifest(unittest.TestCase):
    def test_a_rerun_of_some_items_keeps_the_others(self):
        m = Machine(self)
        m.file("notes/plan.txt")
        m.file("todo.txt")
        m.backup()
        (m.dev / "todo.txt").unlink()
        m.backup(only=["dev-folder-*"])
        items = m.items()
        self.assertEqual(items["dev-root-files"]["Status"], "ok")
        self.assertEqual(items["dev-folder-notes"]["Status"], "ok")

    def test_reports_items_that_need_attention(self):
        m = Machine(self)
        m.file("todo.txt")
        self.assertEqual(m.backup(), ["docker-volumes"])
        m.docker_up = True
        self.assertEqual(m.backup(), [])


if __name__ == "__main__":
    unittest.main()
