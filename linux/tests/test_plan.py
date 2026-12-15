"""Tests for linux/plan.py, the restore plan on Linux: a scan's catalog of the Linux restore's steps
and their items, the groups found in it and their state, turning a group off or on in the plan's
own keys, and what a Back up leaves out, as lib/Plan.ps1 does on Windows (#33). They run on any OS.

    python3 -m unittest discover -s linux/tests -p test_plan.py
"""

import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import plan  # noqa: E402
import restore_linux  # noqa: E402


def item(key, size=None, group=None):
    i = {
        "key": key,
        "label": key,
        "detail": "",
        "status": "",
        "view": "",
        "viewKind": "",
        "size": size,
    }
    if group:
        i["group"] = group
    return i


def step(name, group, *lists):
    return {
        "name": name,
        "group": group,
        "groups": [{"id": lid, "items": items} for lid, items in lists],
    }


# A catalog of the Linux restore's steps, as plan.scan_catalog lists them: one app, a secret
# variable, a dev folder of 2 MB, and the git-config step holding the SSH keys.
CATALOG = {
    "steps": [
        step("packages", "apps", ("linux-packages", [item("Mozilla.Firefox")])),
        step("env-user", "settings", ("env-user", [item("GH_TOKEN")])),
        step("git-config", "developer-tools", ("files", [item("dev/gitconfig", 120)])),
        step("dev-extras", "developer-tools", ("extras", [item("dev-folder-notes", 2097152)])),
    ]
}


class PlanText(unittest.TestCase):
    def test_no_plan_or_one_that_is_not_json_restores_everything(self):
        for text in (None, "", "not json", "[1, 2]"):
            with self.subTest(text=text):
                self.assertEqual(
                    plan.read_plan(text), {"SkipSteps": [], "LinuxSkipSteps": [], "Skip": {}}
                )

    def test_keeps_its_other_keys_and_lowercases_the_steps(self):
        p = plan.read_plan(
            json.dumps(
                {"Note": "mine", "SkipSteps": ["Winget"], "Skip": {"extras": ["App-X", None]}}
            )
        )
        self.assertEqual(p["Note"], "mine")
        self.assertEqual(p["SkipSteps"], ["winget"])
        self.assertEqual(p["LinuxSkipSteps"], [])
        self.assertEqual(p["Skip"], {"extras": ["App-X"]})


class Groups(unittest.TestCase):
    def groups(self, p=None):
        return {g["id"]: g for g in plan.plan_groups(CATALOG, plan.read_plan(json.dumps(p or {})))}

    def test_lists_each_group_found_with_its_items_and_their_total_size(self):
        g = self.groups()
        self.assertEqual(
            [x["id"] for x in plan.plan_groups(CATALOG, plan.read_plan(None))],
            [x["id"] for x in restore_linux.load_groups()],
        )
        self.assertEqual(
            (g["apps"]["found"], g["apps"]["state"], g["apps"]["items"]), (True, "on", 1)
        )
        self.assertEqual(g["developer-tools"]["size"], 2097152 + 120)
        self.assertFalse(g["games"]["found"])
        self.assertFalse(g["your-files"]["found"])

    def test_a_group_is_off_when_its_steps_are_off_on_both_restores(self):
        g = self.groups({"SkipSteps": ["winget", "choco"], "LinuxSkipSteps": ["packages"]})
        self.assertEqual(g["apps"]["state"], "off")

    def test_a_group_is_partly_on_when_one_restore_still_has_its_step_or_an_item_is_unticked(self):
        self.assertEqual(self.groups({"LinuxSkipSteps": ["packages"]})["apps"]["state"], "some")
        g = self.groups({"Skip": {"extras": ["dev-folder-notes"]}})
        self.assertEqual(g["developer-tools"]["state"], "some")
        self.assertEqual(g["settings"]["state"], "on")


class YourFiles(unittest.TestCase):
    """Your files in the plan: a synced folder starts unticked, and the plan's Include ticks it."""

    def synced(self, key, size):
        i = item(key, size)
        i["synced"] = "dropbox"
        return i

    def groups(self, p):
        catalog = {
            "steps": [
                step(
                    "your-files",
                    "your-files",
                    ("extras", [item("files-documents", 100)]),
                    ("your-files", [self.synced("Documents/Recipes", 5000)]),
                )
            ]
        }
        return {g["id"]: g for g in plan.plan_groups(catalog, plan.read_plan(json.dumps(p)))}

    def test_keeps_include_only_once_it_names_something(self):
        self.assertNotIn("Include", plan.read_plan('{"SkipSteps": []}'))
        p = plan.read_plan('{"Include": {"your-files": ["Documents/Recipes", null]}}')
        self.assertEqual(p["Include"], {"your-files": ["Documents/Recipes"]})

    def test_counts_a_synced_folder_only_once_the_plan_includes_it(self):
        g = self.groups({})["your-files"]
        self.assertEqual((g["found"], g["state"], g["size"]), (True, "on", 100))
        g = self.groups({"Include": {"your-files": ["Documents/Recipes"]}})["your-files"]
        self.assertEqual((g["state"], g["size"]), ("on", 5100))
        g = self.groups({"Skip": {"extras": ["files-documents"]}})["your-files"]
        self.assertEqual(g["state"], "some")

    def test_still_finds_a_group_that_holds_only_synced_folders(self):
        catalog = {
            "steps": [
                step("your-files", "your-files", ("extras", [self.synced("files-documents", 900)]))
            ]
        }
        g = {x["id"]: x for x in plan.plan_groups(catalog, plan.read_plan(None))}["your-files"]
        self.assertEqual((g["found"], g["size"]), (True, 0))

    def test_a_folder_is_left_out_once_the_your_files_step_is_off_in_both_restores(self):
        self.assertEqual(plan.extras_step("files-documents"), ("your-files", None))
        self.assertFalse(
            plan.leaves_out(plan.to_plan({"LinuxSkipSteps": ["your-files"]}), "your-files")
        )
        both = {"SkipSteps": ["your-files"], "LinuxSkipSteps": ["your-files"]}
        self.assertTrue(plan.leaves_out(plan.to_plan(both), "your-files"))


class Wifi(unittest.TestCase):
    """Wi-Fi networks in the plan: the wifi step on both restores, each network an item of it."""

    def test_the_networks_are_left_out_once_the_wifi_step_is_off_in_both_restores(self):
        self.assertEqual(plan.extras_step("wifi"), ("wifi", None))
        self.assertFalse(plan.leaves_out(plan.to_plan({"LinuxSkipSteps": ["wifi"]}), "wifi"))
        both = {"SkipSteps": ["wifi"], "LinuxSkipSteps": ["wifi"]}
        self.assertTrue(plan.leaves_out(plan.to_plan(both), "wifi"))

    def test_a_network_the_plan_unticks_is_left_out(self):
        p = plan.to_plan({"Skip": {"wifi": ["Cafe"]}})
        self.assertTrue(plan.leaves_out(p, "wifi", "wifi", "Cafe"))
        self.assertFalse(plan.leaves_out(p, "wifi", "wifi", "Home"))


class SetGroup(unittest.TestCase):
    def test_turns_a_group_off_in_both_restores_steps_and_on_again(self):
        off = plan.set_plan_group(plan.read_plan(None), CATALOG, "apps", off=True)
        self.assertEqual(off["SkipSteps"], ["choco", "winget"])
        self.assertEqual(off["LinuxSkipSteps"], ["packages"])
        self.assertEqual(plan.plan_groups(CATALOG, off)[0]["state"], "off")
        on = plan.set_plan_group(off, CATALOG, "apps", off=False)
        self.assertEqual((on["SkipSteps"], on["LinuxSkipSteps"]), ([], []))

    def test_turning_one_group_on_leaves_another_groups_choices_alone(self):
        p = plan.set_plan_group(plan.read_plan(None), CATALOG, "settings", off=True)
        p = plan.set_plan_group(p, CATALOG, "developer-tools", off=True)
        p = plan.set_plan_group(p, CATALOG, "settings", off=False)
        self.assertIn("dev-extras", p["LinuxSkipSteps"])
        self.assertIn("git-config", p["SkipSteps"])
        self.assertNotIn("env-user", p["LinuxSkipSteps"])
        self.assertNotIn("prefs", p["SkipSteps"])

    def test_unticks_its_own_items_in_a_step_that_holds_another_groups_too(self):
        catalog = {
            "steps": CATALOG["steps"]
            + [
                step(
                    "docker-volumes",
                    "developer-tools",
                    ("docker-volumes", [item("db"), item("saves", group="games")]),
                )
            ]
        }
        p = plan.set_plan_group(plan.read_plan(None), catalog, "games", off=True)
        self.assertEqual(p["Skip"], {"docker-volumes": ["saves"]})
        self.assertEqual(p["LinuxSkipSteps"], [])
        p = plan.set_plan_group(p, catalog, "developer-tools", off=True)
        self.assertNotIn("docker-volumes", p["LinuxSkipSteps"])
        self.assertEqual(p["Skip"]["docker-volumes"], ["db", "saves"])

    def test_refuses_a_group_that_is_not_one(self):
        with self.assertRaises(ValueError):
            plan.set_plan_group(plan.read_plan(None), CATALOG, "music", off=True)


class LeavesOut(unittest.TestCase):
    def test_leaves_out_an_item_the_plan_unticks_whatever_its_case(self):
        p = plan.read_plan(json.dumps({"Skip": {"extras": ["Dev-Folder-Notes"]}}))
        self.assertTrue(plan.leaves_out(p, "dev-extras", "extras", "dev-folder-notes"))
        self.assertFalse(plan.leaves_out(p, "dev-extras", "extras", "dev-root-files"))

    def test_keeps_a_step_the_windows_restore_still_has(self):
        p = plan.read_plan(json.dumps({"LinuxSkipSteps": ["dev-extras"]}))
        self.assertFalse(plan.leaves_out(p, "dev-extras", "extras", "dev-root-files"))
        p["SkipSteps"] = ["dev-extras"]
        self.assertTrue(plan.leaves_out(p, "dev-extras", "extras", "dev-root-files"))

    def test_the_ssh_keys_go_with_git_config_here_and_app_data_on_windows(self):
        p = plan.read_plan(json.dumps({"LinuxSkipSteps": ["git-config"]}))
        self.assertFalse(
            plan.leaves_out(p, "git-config", "extras", "app-ssh", windows_step="app-data")
        )
        p["SkipSteps"] = ["app-data"]
        self.assertTrue(
            plan.leaves_out(p, "git-config", "extras", "app-ssh", windows_step="app-data")
        )

    def test_a_step_off_that_only_this_restore_has_is_left_out(self):
        p = plan.read_plan(json.dumps({"LinuxSkipSteps": ["packages"]}))
        self.assertTrue(plan.leaves_out(p, "packages"))


class ScanCatalog(unittest.TestCase):
    """A scan folder as linux/scan.py writes it: data/apps.json, the settings export under
    data/settings, and the extras listed (not archived) in extras/manifest.json."""

    def setUp(self):
        self.root = Path(tempfile.mkdtemp(prefix="hopover-plan-"))
        self.addCleanup(shutil.rmtree, self.root, True)
        self.scan = self.root / "scan"
        data = self.scan / "data"
        self.write(
            data / "apps.json",
            {
                "apps": [
                    {"catalogKey": "Mozilla.Firefox", "apt": "firefox"},
                    {"flatpak": "org.example.Tool"},
                ]
            },
        )
        self.write(
            data / "settings" / "windows" / "env-user.json",
            {"Variables": {}, "SecretNames": ["GH_TOKEN"]},
        )
        self.write(
            data / "settings" / "dev" / "packages.json",
            {"Npm": ["typescript"], "Cargo": [], "Uv": ["ruff"]},
        )
        self.write(
            data / "settings" / "dev" / "repos.json",
            [{"Path": "hopover", "Url": "https://example.com/h.git", "Branch": "main"}],
        )
        (data / "settings" / "dev" / "gitconfig").write_text(
            "[user]\n  name = Me\n", encoding="utf-8", newline="\n"
        )
        self.write(data / "settings" / "vscode" / "settings.json", {"editor.fontSize": 13})
        (data / "settings" / "vscode" / "extensions.txt").write_text(
            "ms-python.python\n", encoding="utf-8"
        )
        self.write(
            data / "settings" / "claude" / "mcp-servers.json",
            {"user": {"docs": {"type": "http", "url": "https://example.com/mcp"}}},
        )
        self.write(data / "settings" / "codex" / "config.toml", "model = 'x'\n")
        self.write(
            self.scan / "extras" / "manifest.json",
            {
                "Computer": "box",
                "Updated": "2026-12-12 09:00",
                "Items": [
                    {
                        "Name": "app-ssh",
                        "File": "app-ssh.zip",
                        "RestoreTo": "~/.ssh",
                        "Files": 2,
                        "Bytes": 3000,
                        "Status": "listed",
                    },
                    {
                        "Name": "dev-folder-notes",
                        "File": "dev-folder-notes.zip",
                        "RestoreTo": "~/dev/",
                        "Files": 4,
                        "Bytes": 2097152,
                        "Status": "listed",
                    },
                    {
                        "Name": "dev-uncommitted",
                        "File": None,
                        "Files": 0,
                        "Bytes": 0,
                        "Status": "skipped",
                    },
                    {
                        "Name": "docker-volumes",
                        "File": "docker-volumes",
                        "Files": 1,
                        "Bytes": 0,
                        "Status": "listed",
                        "Volumes": ["pgdata"],
                    },
                ],
            },
        )
        self.catalog = plan.scan_catalog(self.scan, self.root / "user-data" / "restore-plan.json")

    def write(self, path, value):
        path.parent.mkdir(parents=True, exist_ok=True)
        text = value if isinstance(value, str) else json.dumps(value)
        path.write_text(text, encoding="utf-8")

    def keys(self, name):
        s = next(s for s in self.catalog["steps"] if s["name"] == name)
        return {g["id"]: [i["key"] for i in g["items"]] for g in s["groups"]}

    def test_lists_the_linux_restores_steps_in_its_order_each_with_its_group(self):
        self.assertEqual(
            [s["name"] for s in self.catalog["steps"]], [n for n, _ in restore_linux.STEPS]
        )
        for s in self.catalog["steps"]:
            self.assertEqual(s["group"], restore_linux.step_group(s["name"]))
            self.assertIs(s["admin"], False)

    def test_keys_each_app_by_its_catalog_key_or_else_its_source_id(self):
        self.assertEqual(
            self.keys("packages"), {"linux-packages": ["Mozilla.Firefox", "org.example.Tool"]}
        )

    def test_lists_each_steps_items_in_the_keys_restore_linux_reads(self):
        self.assertEqual(self.keys("env-user"), {"env-user": ["GH_TOKEN"]})
        self.assertEqual(self.keys("dev-packages"), {"npm": ["typescript"], "uv": ["ruff"]})
        self.assertEqual(
            self.keys("git-config"), {"files": ["dev/gitconfig"], "extras": ["app-ssh"]}
        )
        self.assertEqual(self.keys("repos"), {"repos": ["hopover"]})
        self.assertEqual(self.keys("dev-extras"), {"extras": ["dev-folder-notes"]})
        self.assertEqual(
            self.keys("vscode"),
            {"files": ["vscode/settings.json"], "vscode-extensions": ["ms-python.python"]},
        )
        self.assertEqual(self.keys("claude"), {"mcp": ["docs"]})
        self.assertEqual(self.keys("codex"), {"files": ["codex/config.toml"]})
        self.assertEqual(self.keys("docker-volumes"), {"docker-volumes": ["pgdata"]})

    def test_gives_files_and_archives_their_size(self):
        sizes = {
            i["key"]: i["size"]
            for s in self.catalog["steps"]
            for g in s["groups"]
            for i in g["items"]
        }
        self.assertEqual(sizes["dev-folder-notes"], 2097152)
        self.assertEqual(sizes["app-ssh"], 3000)
        self.assertEqual(sizes["dev/gitconfig"], len("[user]\n  name = Me\n"))
        self.assertIsNone(sizes["Mozilla.Firefox"])

    def test_lets_each_config_file_be_viewed_and_nothing_it_only_lists(self):
        views = {
            i["key"]: (i["view"], i["viewKind"])
            for s in self.catalog["steps"]
            for g in s["groups"]
            for i in g["items"]
        }
        # A config file is viewed from the scan's data folder, as lib/Plan.ps1's views are.
        self.assertEqual(views["dev/gitconfig"], ("settings/dev/gitconfig", "file"))
        self.assertEqual(views["vscode/settings.json"], ("settings/vscode/settings.json", "file"))
        self.assertEqual(views["codex/config.toml"], ("settings/codex/config.toml", "file"))
        # The extras a scan lists aren't archived, so there is nothing of theirs to view.
        self.assertEqual(views["dev-folder-notes"], ("", ""))
        self.assertEqual(views["app-ssh"], ("", ""))
        self.assertEqual(views["Mozilla.Firefox"], ("", ""))

    def test_finds_the_groups_of_what_it_lists_and_has_no_plan_yet(self):
        groups = {g["id"]: g for g in self.catalog["groups"]}
        self.assertTrue(groups["apps"]["found"])
        self.assertTrue(groups["settings"]["found"])
        self.assertTrue(groups["developer-tools"]["found"])
        self.assertFalse(groups["games"]["found"])
        self.assertIsNone(self.catalog["planText"])
        self.assertEqual(self.catalog["reports"], [])

    def test_turning_developer_tools_off_leaves_the_ssh_keys_out_though_windows_has_them_elsewhere(
        self,
    ):
        # app-ssh is git-config's (Developer tools) here, but Restore.ps1 puts it back in
        # app-data (Settings), which turning the group off doesn't touch: so it is unticked.
        p = plan.set_plan_group(plan.read_plan(None), self.catalog, "developer-tools", off=True)
        self.assertIn("git-config", p["LinuxSkipSteps"])
        self.assertNotIn("app-data", p["SkipSteps"])
        self.assertEqual(p["Skip"], {"extras": ["app-ssh"]})
        self.assertTrue(
            plan.leaves_out(p, "git-config", "extras", "app-ssh", windows_step="app-data")
        )
        groups = {g["id"]: g["state"] for g in plan.plan_groups(self.catalog, p)}
        self.assertEqual(groups["developer-tools"], "off")
        on = plan.set_plan_group(p, self.catalog, "developer-tools", off=False)
        self.assertEqual((on["LinuxSkipSteps"], on["Skip"]), ([], {}))

    def test_shows_the_plan_the_data_folder_holds(self):
        path = self.root / "user-data" / "restore-plan.json"
        self.write(path, {"SkipSteps": [], "LinuxSkipSteps": ["packages"], "Skip": {}})
        catalog = plan.scan_catalog(self.scan, path)
        self.assertIn("packages", catalog["planText"])
        self.assertEqual(catalog["groups"][0]["state"], "some")


if __name__ == "__main__":
    unittest.main()
