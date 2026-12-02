import os
import re
from nemo import sync_nemo
import subprocess
from pathlib import Path

HOME = Path.home()
SSH_CONFIG = HOME / ".ssh" / "config"
NEMO_ACTIONS = Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local/share") / "nemo/actions"
LOCAL_APPS = HOME / ".local" / "share" / "applications"
HIVE_SCRIPT = HOME / ".local" / "bin" / "hive"

SOURCE_DIRS = [
    Path("/usr/share/applications"),
    Path("/var/lib/flatpak/exports/share/applications"),
    HOME / ".local/share/flatpak/exports/share/applications",
    LOCAL_APPS,
]


def get_workers():
    workers = {}
    if not SSH_CONFIG.exists():
        return workers

    for line in SSH_CONFIG.read_text(errors="replace").splitlines():
        m = re.match(r"^\s*Host\s+(worker-[A-Za-z0-9_.-]+)\s*(?:#.*)?$", line)
        if m:
            workers[m.group(1)] = m.group(1)

    if NEMO_ACTIONS.exists():
        for nf in NEMO_ACTIONS.glob("*.nemo_action"):
            content = nf.read_text(errors="replace")
            name_m = re.search(r"^Name=(.+)$", content, re.M)
            exec_m = re.search(r'(?:run-on-worker|hive"?\s+run)\s+(worker-\S+)', content)
            if name_m and exec_m and exec_m.group(1) in workers:
                workers[exec_m.group(1)] = name_m.group(1).strip()

    return workers


def sync_file(src: Path, dst: Path, workers: dict):
    source_path = dst if dst.exists() else src
    text = source_path.read_text(errors="replace")

    preamble = []
    sections = []
    for line in text.splitlines():
        if line.startswith("[") and line.endswith("]"):
            sections.append([line, []])
        elif sections:
            sections[-1][1].append(line)
        else:
            preamble.append(line)

    entry = next((s for s in sections if s[0] == "[Desktop Entry]"), None)
    if not entry:
        return False

    kv = {}
    for l in entry[1]:
        if "=" in l and not l.lstrip().startswith("#"):
            k, v = l.split("=", 1)
            kv[k.strip()] = v.strip()

    if kv.get("Type") != "Application":
        return False
    if kv.get("NoDisplay", "").lower() == "true" or kv.get("Hidden", "").lower() == "true":
        return False

    removed_ids = set(workers.keys())
    kept_sections = []
    for header, lines in sections:
        m = re.match(r"^\[Desktop Action (.+)\]$", header)
        if m and any(("run-on-worker" in l or "hive run" in l) for l in lines):
            removed_ids.add(m.group(1))
            continue
        kept_sections.append([header, lines])

    worker_ids = list(workers.keys())
    actions_idx = next((i for i, l in enumerate(entry[1]) if l.startswith("Actions=")), None)
    if actions_idx is not None:
        existing = [a for a in entry[1][actions_idx].split("=", 1)[1].split(";") if a and a not in removed_ids]
        entry[1][actions_idx] = "Actions=" + ";".join(existing + worker_ids) + ";"
    else:
        entry[1].append("Actions=" + ";".join(worker_ids) + ";")

    for alias, label in workers.items():
        kept_sections.append([
            f"[Desktop Action {alias}]",
            [
                f"Name=Run on {label}",
                f'Exec={HIVE_SCRIPT} run {alias} "{dst}"',
            ],
        ])

    out_lines = list(preamble)
    for header, lines in kept_sections:
        if out_lines and out_lines[-1] != "":
            out_lines.append("")
        out_lines.append(header)
        out_lines.extend(lines)

    if dst.is_symlink():
        dst.unlink()
    dst.write_text("\n".join(out_lines) + "\n")
    return True


def main():
    LOCAL_APPS.mkdir(parents=True, exist_ok=True)
    workers = get_workers()
    alias = os.environ.get("HIVE_WORKER_ALIAS")
    if alias in workers:
        workers[alias] = os.environ.get("HIVE_WORKER_LABEL", alias)
    sync_nemo(workers, NEMO_ACTIONS, HIVE_SCRIPT)
    if not workers:
        print("No 'Host worker-*' entries found in ~/.ssh/config.")
        return

    seen = set()
    count = 0
    for d in SOURCE_DIRS:
        if not d.exists():
            continue
        for f in sorted(d.glob("*.desktop")):
            if f.name in seen:
                continue
            seen.add(f.name)
            if sync_file(f, LOCAL_APPS / f.name, workers):
                count += 1

    subprocess.run(["update-desktop-database", str(LOCAL_APPS)], check=False)
    print(f"Synced {len(workers)} worker action(s) across {count} applications.")


if __name__ == "__main__":
    main()
