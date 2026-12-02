import sys
import subprocess
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib/hive"))
from media_bridge import RemoteSession


class BridgeTests(unittest.TestCase):
    def setUp(self):
        self.session = RemoteSession("worker-wsl", "101", "/tmp/hive-launch.ABC123def4")

    def test_no_player_and_active_player(self):
        for output, expected in [("", []), ("vlc\n", ["vlc"])]:
            with patch.object(self.session, "remote", return_value=subprocess.CompletedProcess([], 0, output)):
                self.assertEqual(self.session.probe(), (True, expected))

    def test_stopped_or_disconnected(self):
        for code, expected in [(42, False), (255, None)]:
            with patch.object(self.session, "remote", return_value=subprocess.CompletedProcess([], code, "")):
                self.assertEqual(self.session.probe(), (expected, []))

    def test_quit_is_guarded_by_unique_session(self):
        with patch.object(self.session, "remote", return_value=subprocess.CompletedProcess([], 0, "")) as remote:
            self.assertTrue(self.session.stop())
            command = remote.call_args.args[0]
            self.assertIn("/tmp/hive-launch.ABC123def4/pid", command)
            self.assertIn('kill -0 "$pid"', command)
            self.assertTrue(command.endswith("xpra stop :101"))
        for code, success in [(42, True), (255, False)]:
            with patch.object(self.session, "remote", return_value=subprocess.CompletedProcess([], code, "")):
                self.assertEqual(self.session.stop(), success)

    def test_player_control_only_targets_detected_player(self):
        with patch.object(self.session, "remote") as remote:
            self.assertNotEqual(self.session.playerctl(None, "play-pause").returncode, 0)
            remote.assert_not_called()
            self.session.playerctl("vlc.instance123", "play-pause")
            self.assertIn("playerctl --player vlc.instance123 play-pause", remote.call_args.args[0])
            self.assertIn("/tmp/hive-launch.ABC123def4/bus", remote.call_args.args[0])

    def test_ssh_timeout_is_bounded(self):
        with patch("media_bridge.subprocess.run", side_effect=subprocess.TimeoutExpired("ssh", 4)):
            self.assertEqual(self.session.probe(), (None, []))


if __name__ == "__main__":
    unittest.main()
