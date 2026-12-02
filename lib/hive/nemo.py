"""Manage Hive's Nemo actions and their shared context-menu submenu."""
import json
import os
import re
import shutil
import tempfile
from pathlib import Path

MENU = "Run on..."
LOCAL = "hive-local"
MARKER = "# Managed by Hive"
ALIAS = re.compile(r"worker-[A-Za-z0-9_.-]+")


def atomic_write(path, text):
    if path.exists() and path.read_text() == text:
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8",
                                     dir=path.parent, delete=False) as handle:
        temp = Path(handle.name)
        handle.write(text)
    try:
        os.replace(temp, path)
    finally:
        temp.unlink(missing_ok=True)


def legacy_action(path, text):
    if path.stem in {"worker-local", "run-on-worker-local"} and "Exec=xdg-open %F" in text:
        return True
    alias = path.stem.removeprefix("run-on-")
    return bool(ALIAS.fullmatch(alias) and re.search(
        r'^Exec=.*(?:/run-on-worker|/hive)\s+(?:run\s+)?'
        + re.escape(alias) + r'\s', text, re.M))


def merge_layout(layout, desired, obsolete):
    if not isinstance(layout, dict) or not isinstance(layout.get("toplevel"), list):
        raise ValueError("Invalid Nemo layout: missing toplevel array")
    # The editor uses complete filenames, despite the outdated format docs.
    # Nemo 6.2-6.6 can free an invalid suffix-less UUID twice in C.
    managed = desired | obsolete | {"worker-local", "run-on-worker-local"}
    managed |= {"run-on-" + stem for stem in desired if ALIAS.fullmatch(stem)}
    uuids = managed | {stem + suffix for stem in managed
                       for suffix in ("@untracked", ".nemo_action")}

    def prune(nodes):
        result = []
        for node in nodes:
            if not isinstance(node, dict):
                raise ValueError("Invalid Nemo layout node")
            if node.get("type") == "action":
                uuid = node.get("uuid")
                if uuid in uuids:
                    continue
                if not isinstance(uuid, str) or not uuid:
                    raise ValueError("Invalid Nemo action identifier")
                # Migrate legacy identifiers safely, retaining unrelated actions.
                if not uuid.endswith(".nemo_action"):
                    node["uuid"] = uuid.removesuffix("@untracked") + ".nemo_action"
                node.setdefault("accelerator", None)
            if node.get("type") == "submenu":
                children = node.get("children")
                if not isinstance(children, list):
                    raise ValueError("Invalid Nemo submenu")
                node["children"] = prune(children)
                label = node.get("user-label") or node.get("uuid")
                if label in ("Run on Worker", "Run on Workers") and children and not node["children"]:
                    continue
            result.append(node)
        return result

    root = layout["toplevel"] = prune(layout["toplevel"])
    menu = next((n for n in root if n.get("type") == "submenu"
                 and n.get("uuid") == MENU), None)
    if menu is None:
        menu = {"uuid": MENU, "type": "submenu", "position": len(root),
                "user-label": MENU, "user-icon": None, "accelerator": None, "children": []}
        root.append(menu)
    menu["user-label"] = MENU
    menu.setdefault("accelerator", None)
    for stem in [LOCAL] + sorted(desired - {LOCAL}):
        menu["children"].append({
            "uuid": stem + ".nemo_action", "type": "action",
            "position": len(menu["children"]), "user-label": None, "user-icon": None,
            "accelerator": None,
        })
    def positions(nodes):
        for i, node in enumerate(nodes):
            node["position"] = i
            if node.get("type") == "submenu":
                positions(node["children"])
    positions(root)
    return layout


def sync_nemo(workers, actions_dir, hive_script, config_home=None):
    config = Path(config_home or os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    # Nemo 6.2-6.6 load this path in nemo-action-manager.c.
    layout_path = config / "nemo" / "actions-tree.json"
    actions_dir.mkdir(parents=True, exist_ok=True)
    desired = {LOCAL: ("Local (Mint)", "Open locally on Linux Mint", "xdg-open %F")}
    for alias, label in workers.items():
        if ALIAS.fullmatch(alias):
            desired[alias] = (label.replace("\n", " ").replace("\r", " "),
                              f"Run on {alias}", f'"{hive_script}" run {alias} %F')
    existing = {}
    for path in actions_dir.glob("*.nemo_action"):
        text = path.read_text(errors="replace")
        if MARKER in text or legacy_action(path, text):
            existing[path.stem] = path
    for stem in desired:
        path = actions_dir / (stem + ".nemo_action")
        if path.exists() and stem not in existing:
            raise ValueError(f"Unrelated Nemo action already exists: {path}")

    obsolete = set(existing) - set(desired)
    original = layout_path.read_text() if layout_path.exists() else None
    layout = json.loads(original) if original is not None else {"toplevel": []}
    updated = merge_layout(layout, set(desired), obsolete)
    serialized = json.dumps(updated, ensure_ascii=False, indent=2) + "\n"

    for stem, (name, comment, command) in desired.items():
        atomic_write(actions_dir / (stem + ".nemo_action"),
                     f"{MARKER}\n[Nemo Action]\nName={name}\nComment={comment}\n"
                     f"Exec={command}\nSelection=s\nExtensions=any;\nQuote=double\n")
    if original != serialized:
        if original is not None:
            backup = layout_path.with_name("actions-tree.json.hive-backup")
            if not backup.exists():
                shutil.copy2(layout_path, backup)
        atomic_write(layout_path, serialized)
    for stem in obsolete:
        existing[stem].unlink()
    print(f"Synced Nemo Run on... menu ({len(desired)} destination(s)).")
