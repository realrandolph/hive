import os
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib/hive"))
from file_share import remote_mount_command, sftp_command


class FileShareTests(unittest.TestCase):
    def test_read_only_scoped_share(self):
        path = "/home/test/a folder's files"
        cmd = sftp_command(path)
        self.assertEqual(cmd[3], ":local:" + path)
        self.assertIn("--read-only", cmd)
        self.assertIn("--stdio", cmd)
        self.assertEqual(cmd[cmd.index("--vfs-cache-mode") + 1], "off")
        self.assertNotIn("--copy-links", cmd)

    def test_mount_is_private_and_read_only(self):
        cmd = remote_mount_command("/tmp/hive-launch.ABC123def4/files")
        self.assertIn("passive,ro,auto_unmount,dir_cache=no", cmd)
        self.assertIn("fusermount3 -uz", cmd)
        self.assertIn("rmdir", cmd)
        self.assertNotIn("rm -rf", cmd)

    def test_invalid_mount_rejected(self):
        for mount in ("/home", "/tmp/hive-launch.abc/files", "/tmp/hive-launch.ABC123def4/files;echo x"):
            with self.assertRaises(ValueError):
                remote_mount_command(mount)


if __name__ == "__main__":
    unittest.main()
