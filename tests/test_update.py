import base64
import io
import json
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib/hive"))
import update
import verify_release


def add_file(tar, name, content):
    info = tarfile.TarInfo(name)
    info.size = len(content)
    tar.addfile(info, io.BytesIO(content))


class UpdateTests(unittest.TestCase):
    def test_version(self):
        self.assertGreater(update.version("1.10.0"), update.version("1.2.9"))
        for bad in ("1.2.3-rc", "../bad", "01.2.3"):
            with self.assertRaises(ValueError):
                update.version(bad)

    def test_no_downgrade(self):
        with patch.object(update, "release_info", return_value="v1.2.0"), patch.object(update, "download") as download:
            update.update("1.3.0")
            download.assert_not_called()

    def test_fail_closed(self):
        with patch.object(update, "release_info", return_value="v1.4.0"), \
                patch.object(update, "download"), patch.object(update, "release_commit", return_value="a"*40), \
                patch.object(update, "verify", side_effect=ValueError("bad signature")), \
                patch.object(update, "extract_installer") as extract, patch.object(update.subprocess, "run") as run:
            with self.assertRaises(ValueError):
                update.update("1.3.0")
            extract.assert_not_called()
            run.assert_not_called()

    def test_explicit_override(self):
        with patch.object(update, "release_info", return_value="v1.4.0"), \
                patch.object(update, "download") as download, patch.object(update, "verify") as verify, \
                patch.object(update, "extract_installer") as extract, patch.object(update.subprocess, "run") as run:
            update.update("1.3.0", True)
            verify.assert_not_called()
            self.assertEqual(download.call_count, 1)
            extract.assert_called_once()
            run.assert_called_once()

    def test_archive_version_and_paths(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp)
            inner = io.BytesIO()
            with tarfile.open(fileobj=inner, mode="w:gz") as tar:
                add_file(tar, "VERSION", b"1.4.0\n")
            body = b"main \"$@\" 3<&0 <<'HIVE_PAYLOAD'\n" + base64.b64encode(inner.getvalue()) + b"\nHIVE_PAYLOAD\n"
            archive = p / "archive.tar.gz"
            with tarfile.open(archive, "w:gz") as tar:
                add_file(tar, "hive-linux.run", body)
            update.extract_installer(archive, p / "installer", "1.4.0")
            self.assertEqual((p / "installer").read_bytes(), body)
            with self.assertRaises(ValueError):
                update.extract_installer(archive, p / "bad", "1.5.0")
            with tarfile.open(archive, "w:gz") as tar:
                add_file(tar, "../outside", body)
            with self.assertRaises(ValueError):
                update.extract_installer(archive, p / "bad", "1.4.0")

    def test_digest_mismatch(self):
        with tempfile.TemporaryDirectory() as tmp:
            artifact = Path(tmp) / update.ASSET
            artifact.write_bytes(b"tampered")
            statement = {"_type": "https://in-toto.io/Statement/v1",
                         "predicateType": "https://slsa.dev/provenance/v1",
                         "subject": [{"name": artifact.name, "digest": {"sha256": "0"*64}}]}
            with self.assertRaises(ValueError):
                verify_release.verify_statement("application/vnd.in-toto+json", json.dumps(statement), artifact)


if __name__ == "__main__":
    unittest.main()
