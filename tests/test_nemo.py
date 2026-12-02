import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib/hive"))
from nemo import sync_nemo


class NemoTests(unittest.TestCase):
    def test_merge_and_sync(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            actions = base / "actions"
            actions.mkdir()
            layout = base / "nemo/actions-tree.json"
            layout.parent.mkdir()
            other = {"type": "action", "uuid": "other.nemo_action",
                     "position": 0, "user-label": "Keep me", "accelerator": "F8"}
            old = {"toplevel": [other, {"type": "submenu", "uuid": "Run on Worker",
                   "children": [{"type": "action", "uuid": "run-on-worker-office@untracked"}]}]}
            layout.write_text(json.dumps(old))
            (actions / "run-on-worker-office.nemo_action").write_text(
                "Name=Office\nExec=/home/me/.local/bin/run-on-worker worker-office %F\n")
            (actions / "other.nemo_action").write_text("Name=Other\n")
            workers = {"worker-office": "Office", "worker-lab": "Lab"}
            sync_nemo(workers, actions, base / "hive", base)
            root = json.loads(layout.read_text())["toplevel"]
            self.assertEqual(root[0], other)
            self.assertEqual(len(root), 2)
            self.assertEqual(root[1]["user-label"], "Run on...")
            self.assertEqual([n["uuid"] for n in root[1]["children"]],
                             ["hive-local.nemo_action", "worker-lab.nemo_action",
                              "worker-office.nemo_action"])
            self.assertFalse((actions / "run-on-worker-office.nemo_action").exists())
            self.assertTrue((actions / "other.nemo_action").exists())
            self.assertEqual(json.loads(layout.with_name(
                "actions-tree.json.hive-backup").read_text()), old)
            snapshot = layout.read_text()
            sync_nemo(workers, actions, base / "hive", base)
            self.assertEqual(layout.read_text(), snapshot)
            sync_nemo({}, actions, base / "hive", base)
            root = json.loads(layout.read_text())["toplevel"]
            self.assertEqual([n["uuid"] for n in root[1]["children"]],
                             ["hive-local.nemo_action"])
            self.assertFalse((actions / "worker-office.nemo_action").exists())

    def test_migrate_mixed_layout_from_nemo_6_6(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            actions = base / "actions"
            actions.mkdir()
            layout = base / "nemo/actions-tree.json"
            layout.parent.mkdir()
            original = {"toplevel": [
                {"type": "action", "uuid": "90_new-launcher.nemo_action",
                 "position": 0, "accelerator": None},
                {"type": "submenu", "uuid": "Run on...", "user-label": "Run on...",
                 "children": [{"type": "action", "uuid": uuid} for uuid in (
                     "run-on-worker-wsl.nemo_action", "run-on-worker-local.nemo_action",
                     "hive-local@untracked", "worker-wsl@untracked")]},
                {"type": "action", "uuid": "other@untracked", "accelerator": "F8"}
            ]}
            layout.write_text(json.dumps(original))
            sync_nemo({"worker-wsl": "WSL"}, actions, base / "hive", base)
            root = json.loads(layout.read_text())["toplevel"]
            self.assertEqual(root[0]["uuid"], "90_new-launcher.nemo_action")
            self.assertEqual(root[2]["uuid"], "other.nemo_action")
            self.assertEqual(root[2]["accelerator"], "F8")
            self.assertEqual([n["uuid"] for n in root[1]["children"]],
                             ["hive-local.nemo_action", "worker-wsl.nemo_action"])
            for node in root[1]["children"]:
                self.assertTrue((actions / node["uuid"]).is_file())
                self.assertIsNone(node["accelerator"])
            snapshot = layout.read_text()
            sync_nemo({"worker-wsl": "WSL"}, actions, base / "hive", base)
            self.assertEqual(layout.read_text(), snapshot)

    def test_invalid_layout_is_preserved(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            layout = base / "nemo/actions-tree.json"
            layout.parent.mkdir()
            layout.write_text("invalid")
            with self.assertRaises(ValueError):
                sync_nemo({}, base / "actions", base / "hive", base)
            self.assertEqual(layout.read_text(), "invalid")
            self.assertFalse(list((base / "actions").glob("*.nemo_action")))


if __name__ == "__main__":
    unittest.main()
