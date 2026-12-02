"""Fail-closed release updater; the installed code is the trust bootstrap."""
import argparse
import base64
import io
import json
import os
import re
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

REPO = "realrandolph/hive"
API = "https://api.github.com/repos/" + REPO
RELEASES = "https://github.com/" + REPO + "/releases/download/"
ASSET = "hive-linux.tar.gz"
BUNDLE = ASSET + ".sigstore.json"
HERE = Path(__file__).resolve().parent
MAX_ARCHIVE = 16 * 1024 * 1024


def version(value):
    if not re.fullmatch(r"(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)", value):
        raise ValueError("Invalid stable version: " + repr(value))
    return tuple(map(int, value.split(".")))


def download(url, path, limit):
    subprocess.run(["curl", "-q", "--fail", "--silent", "--show-error", "--location",
                    "--proto", "=https", "--proto-redir", "=https", "--tlsv1.2",
                    "--connect-timeout", "15", "--max-time", "180",
                    "--max-filesize", str(limit), "--output", str(path), url], check=True)
    if path.stat().st_size > limit:
        raise ValueError("Download exceeds size limit")


def get_json(url, work):
    path = work / "metadata.json"
    download(url, path, 2 * 1024 * 1024)
    return json.loads(path.read_text())


def release_info(work):
    data = get_json(API + "/releases/latest", work)
    if data.get("draft") is not False or data.get("prerelease") is not False:
        raise ValueError("Expected a published stable release")
    tag = data["tag_name"]
    if not isinstance(tag, str) or not tag.startswith("v"):
        raise ValueError("Unexpected release tag")
    version(tag[1:])
    return tag


def release_commit(tag, work):
    obj = get_json(API + "/git/ref/tags/" + tag, work)["object"]
    for _ in range(8):
        sha = obj["sha"]
        if not re.fullmatch(r"[0-9a-f]{40}", sha):
            raise ValueError("Invalid Git object ID")
        if obj["type"] == "commit":
            return sha
        if obj["type"] != "tag":
            break
        obj = get_json(API + "/git/tags/" + sha, work)["object"]
    raise ValueError("Release tag does not resolve to a commit")


def verifier_environment(work):
    env = {k: v for k, v in os.environ.items()
           if not k.upper().startswith(("PYTHON", "PIP_", "SIGSTORE_", "TUF_"))}
    env["PIP_CONFIG_FILE"] = os.devnull
    env["XDG_CACHE_HOME"] = str(work / "cache")
    env["XDG_DATA_HOME"] = str(work / "data")
    return env


def verify(archive, bundle, commit, work):
    env = verifier_environment(work)
    venv = work / "verifier"
    subprocess.run([sys.executable, "-I", "-m", "venv", str(venv)], check=True, env=env)
    python = venv / "bin/python"
    subprocess.run([str(python), "-I", "-m", "pip", "--isolated", "install",
                    "--disable-pip-version-check", "--no-input", "--no-cache-dir",
                    "--require-hashes", "--only-binary=:all:",
                    "--index-url", "https://pypi.org/simple",
                    "-r", str(HERE / "sigstore-requirements.txt")], check=True, env=env)
    subprocess.run([str(python), "-I", str(HERE / "verify_release.py"),
                    str(archive), str(bundle), commit], check=True, env=env)


def extract_installer(archive, destination, expected_version):
    # Never extract arbitrary member paths, links or devices.
    with tarfile.open(archive, "r:gz") as package:
        member = package.next()
        if (member is None or member.name != "hive-linux.run" or not member.isfile()
                or member.size > MAX_ARCHIVE):
            raise ValueError("Unexpected installer archive layout")
        content = package.extractfile(member).read(MAX_ARCHIVE + 1)
        if len(content) != member.size or package.next() is not None:
            raise ValueError("Unexpected installer archive contents")
    # Check embedded VERSION without executing downloaded code.
    marker = b"3<&0 <<'HIVE_PAYLOAD'\n"
    _, sep, rest = content.partition(marker)
    encoded, end, tail = rest.partition(b"\nHIVE_PAYLOAD\n")
    if not sep or not end or tail:
        raise ValueError("Invalid installer payload")
    payload = base64.b64decode(b"".join(encoded.split()), validate=True)
    with tarfile.open(fileobj=io.BytesIO(payload), mode="r:gz") as inner:
        member = inner.getmember("VERSION")
        if not member.isfile() or member.size > 64:
            raise ValueError("Invalid installer version")
        actual = inner.extractfile(member).read().decode("ascii").strip()
    if actual != expected_version:
        raise ValueError("Installer version does not match release tag")
    destination.write_bytes(content)


def update(installed, insecure=False):
    current = version(installed)
    with tempfile.TemporaryDirectory(prefix="hive-update-") as tmp:
        work = Path(tmp)
        tag = release_info(work)
        if version(tag[1:]) <= current:
            print(f"Hive {installed} is current (latest stable: {tag}).")
            return
        print(f"Updating Hive {installed} to {tag[1:]}...", flush=True)
        archive = work / ASSET
        download(RELEASES + tag + "/" + ASSET, archive, MAX_ARCHIVE)
        if insecure:
            print("WARNING: --insecure disables attestation verification. "
                  "Trusting the HTTPS download only.", file=sys.stderr, flush=True)
        else:
            commit = release_commit(tag, work)
            bundle = work / BUNDLE
            download(RELEASES + tag + "/" + BUNDLE, bundle, 2 * 1024 * 1024)
            verify(archive, bundle, commit, work)
            print("Release attestation verified.", flush=True)
        installer = work / "hive-linux.run"
        extract_installer(archive, installer, tag[1:])
        subprocess.run(["bash", str(installer)], check=True)
        print(f"Hive {tag[1:]} installer completed.")


def main():
    parser = argparse.ArgumentParser(prog="hive update")
    parser.add_argument("version_file", help=argparse.SUPPRESS)
    parser.add_argument("--insecure", action="store_true",
                        help="Skip attestation verification (unsafe; HTTPS still required)")
    args = parser.parse_args()
    if os.geteuid() == 0:
        parser.error("Run as your normal user, not with sudo")
    try:
        update(Path(args.version_file).read_text().strip(), args.insecure)
    except (OSError, ValueError, KeyError, tarfile.TarError, subprocess.CalledProcessError) as exc:
        print(f"Hive update failed: {exc}", file=sys.stderr)
        if not args.insecure:
            print("No automatic insecure fallback. Use hive update --insecure only if you accept the risk.",
                  file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
