import os
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib/hive"))
from file_share import remote_mount_command, sftp_command, sftp_environment
from unittest.mock import patch


class FileShareTests(unittest.TestCase):
    def test_read_only_scoped_share(self):
        path = "/home/test/a folder's files"
        cmd = sftp_command(path)
        self.assertEqual(cmd[3], ":local:" + path)
        self.assertIn("--read-only", cmd)
        self.assertIn("--stdio", cmd)
        self.assertEqual(cmd[cmd.index("--vfs-cache-mode") + 1], "off")
        self.assertNotIn("--copy-links", cmd)
        self.assertFalse(any(arg.startswith("--local-") for arg in cmd))
        self.assertEqual(cmd[cmd.index("--poll-interval") + 1], "0")

    def test_environment_disables_symlinks_and_overrides(self):
        with patch.dict(os.environ, {"RCLONE_LOCAL_COPY_LINKS": "true", "RCLONE_VFS_CACHE_MODE": "full", "RCLONE_CONFIG": "/unsafe"}):
            env = sftp_environment()
            self.assertEqual(env["RCLONE_LOCAL_COPY_LINKS"], "false")
            self.assertEqual(env["RCLONE_LOCAL_LINKS"], "false")
            self.assertNotIn("RCLONE_VFS_CACHE_MODE", env)
            self.assertNotIn("RCLONE_CONFIG", env)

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
