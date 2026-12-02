"""Serve one host directory read-only to SSHFS over an outbound SSH stream."""
import os
import re
import shlex
import signal
import subprocess
import sys
import time


def remote_mount_command(mount):
    if not re.fullmatch(r"/tmp/hive-launch\.[A-Za-z0-9]{10}/files", mount):
        raise ValueError("Invalid Hive mount path")
    # stdout and stdin must remain pure SFTP packets. Diagnostics use stderr.
    script = """
set -eu
mount=$1
cleanup() {
    if mountpoint -q "$mount"; then
        if command -v fusermount3 >/dev/null; then
            fusermount3 -uz "$mount" || return
        else
            fusermount -uz "$mount" || return
        fi
    fi
    rmdir "$mount" 2>/dev/null || :
}
trap cleanup EXIT
trap 'exit 143' TERM
trap 'exit 129' HUP
trap 'exit 130' INT
mkdir -m 700 -- "$mount"
sshfs :/ "$mount" -f -o passive,ro,auto_unmount,dir_cache=no
"""
    return shlex.join(["sh", "-c", script, "hive-share", mount])


def sftp_command(directory):
    # Explicit local backend, no user config, no symlink following, no disk cache.
    return ["rclone", "serve", "sftp", ":local:" + directory, "--stdio",
            "--read-only", "--config", "/dev/null",
            "--vfs-cache-mode", "off", "--dir-cache-time", "1s",
            "--poll-interval", "0"]


def sftp_environment():
    # Some distro rclone builds do not expose backend flags on the CLI.
    # Use the backend's environment configuration instead. Ignore inherited
    # rclone settings so they cannot broaden the share or enable caching.
    env = {key: value for key, value in os.environ.items()
           if not key.upper().startswith("RCLONE_")}
    env["RCLONE_LOCAL_COPY_LINKS"] = "false"
    env["RCLONE_LOCAL_LINKS"] = "false"
    return env


def bridge(worker, directory, mount):
    if not os.path.isdir(directory):
        raise ValueError("Source directory does not exist")
    if not re.fullmatch(r"worker-[A-Za-z0-9_.-]+", worker):
        raise ValueError("Invalid worker alias")
    remote = ["ssh", "-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5",
              "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=2",
              worker, remote_mount_command(mount)]
    parent = os.getppid()
    children = []
    # Two pipes carry the binary SFTP protocol, no listener or reverse port.
    read_a, write_a = os.pipe()
    read_b, write_b = os.pipe()
    fds = (read_a, write_a, read_b, write_b)
    stopping = False

    def stop(*_):
        nonlocal stopping
        stopping = True

    for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(sig, stop)
    try:
        try:
            children.append(subprocess.Popen(sftp_command(directory), stdin=read_a, stdout=write_b,
                                             env=sftp_environment()))
            children.append(subprocess.Popen(remote, stdin=read_b, stdout=write_a))
        finally:
            for fd in fds:
                os.close(fd)
        while not stopping and os.getppid() == parent and parent != 1:
            if any(child.poll() is not None for child in children):
                if not stopping:
                    print("Hive directory share: SFTP transport closed", file=sys.stderr)
                break
            time.sleep(0.2)
    finally:
        # Close SFTP first, giving the worker a chance to unmount on EOF.
        for child in children:
            if child.poll() is None:
                child.terminate()
            try:
                child.wait(timeout=3)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait()


if __name__ == "__main__":
    try:
        bridge(*sys.argv[1:4])
    except (OSError, ValueError) as exc:
        print(f"Hive directory share: {exc}", file=sys.stderr)
        sys.exit(1)
