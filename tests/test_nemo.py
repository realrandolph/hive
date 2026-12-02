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
            other = {"type": "action", "uuid": "other@untracked",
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
                             ["hive-local@untracked", "worker-lab@untracked",
                              "worker-office@untracked"])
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
                             ["hive-local@untracked"])
            self.assertFalse((actions / "worker-office.nemo_action").exists())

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
