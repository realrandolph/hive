"""Render concise release notes from the README and version-specific changes."""
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REPOSITORY = "https://github.com/realrandolph/hive"
FENCE = chr(96) * 3


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True,
                                   stderr=subprocess.DEVNULL).strip()


def render(tag, target):
    if not re.fullmatch(r"v\d+\.\d+\.\d+", tag):
        raise ValueError("Invalid release tag")
    readme = (ROOT / "README.md").read_text()
    match = re.search(r"(?m)^### 1\. Install or upgrade Hive on your host\n[\s\S]*?^("
                      + FENCE + r"bash\n[^\n]+\n" + FENCE + r")$", readme)
    if not match:
        raise ValueError("Missing one-line installation command in README")
    install = match.group(1)
    changelog = (ROOT / "CHANGELOG.md").read_text()
    match = re.search(r"(?ms)^## " + re.escape(tag) + r"\n(.*?)(?=^## |\Z)", changelog)
    try:
        previous = git("describe", "--first-parent", "--tags", "--match", "v[0-9]*",
                       "--abbrev=0", target + "^")
    except subprocess.CalledProcessError:
        previous = None
    if match:
        changes = match.group(1).strip()
    else:
        revision = previous + ".." + target if previous else target
        changes = git("log", "--first-parent", "--format=- %s", revision)
    if not changes:
        raise ValueError("No release changes found")
    command = chr(96) + "bash hive-linux.run" + chr(96)
    manual = ("Download **hive-linux.tar.gz** from Assets below, extract it, "
              "then double-click **hive-linux.run** (or run " + command + " in the extracted folder).")
    if tag == "v1.0.0":
        manual = ("Download **hive-linux.run** from Assets below, then run "
                  + command + ". This initial release has no installer archive.")
    lines = [
        "## Install or upgrade (Linux Mint)",
        "",
        "Run as your normal user to install the latest release:",
        "",
        install,
        "",
        "**Manual installation of this release:** " + manual,
        "",
        "If Hive v1.3.0 or newer is installed, run " + chr(96) + "hive update" + chr(96) + " for verified updates.",
        "",
        "[Worker setup and full instructions](" + REPOSITORY + "#getting-started).",
        "",
        "## Changes in " + tag,
        "",
        changes,
    ]
    if previous and previous != tag:
        lines += ["", "[Full changelog](" + REPOSITORY + "/compare/" + previous + "..." + tag + ")."]
    return "\n".join(lines) + "\n"


if __name__ == "__main__":
    print(render(*sys.argv[1:3]), end="")
