# Hive

Run applications on other computers alongside your local Linux Mint desktop, without opening a remote desktop.

## Getting started

**Host:** Linux Mint 22+ with Cinnamon. **Workers:** Debian, Ubuntu or WSL2, reachable over SSH. Both require sudo access.

### 1. Install or upgrade Hive on your host

Run as your normal user:

```bash
(tmp=$(mktemp -d) && trap 'rm -rf -- "$tmp"' EXIT && curl -fL https://github.com/realrandolph/hive/releases/latest/download/hive-linux.tar.gz -o "$tmp/hive-linux.tar.gz" && tar -xzf "$tmp/hive-linux.tar.gz" -C "$tmp" && bash "$tmp/hive-linux.run")
```

Alternatively, download `hive-linux.tar.gz` from the [latest release](https://github.com/realrandolph/hive/releases/latest), extract it and run `hive-linux.run`.

### 2. Set up a worker

Download `hive-linux.tar.gz` on the worker and run:

```bash
tar -xzf hive-linux.tar.gz && bash hive-linux.run --worker
```

### 3. Connect and test

Run the registration command printed by the worker installer on your host. For example:

```bash
hive add-worker office 192.168.1.50 alice
hive run worker-office xeyes
```

WSL2 workers may require Windows-side networking configuration.

## Everyday use

Right-click an application in the Cinnamon menu to launch it on a worker. Right-click a file in Nemo and select **Run on...** to open it locally or remotely.

Remote applications can browse the selected file's original directory through a temporary, read-only SSHFS mount. Native tray icons and MPRIS media controls integrate with Cinnamon. Closing the application or disconnecting its client ends the remote session and releases the mount.

| Command | Purpose |
| --- | --- |
| `hive run WORKER TARGET` | Open an application or file remotely |
| `hive add-worker NAME IP [USER]` | Register a worker |
| `hive sync` | Refresh desktop menus |
| `hive --version` | Show installed version |
| `hive --help` | Show help |

## Updates

```bash
hive update
```

Updates verify GitHub build attestations with Sigstore before running the installer. No GitHub CLI or login is required. Verification failures abort installation. `hive update --insecure` explicitly bypasses attestation verification; use it only if you accept the risk. The initial manual installation is the trust bootstrap.

Host updates preserve worker registrations. Workers require SSHFS for file sharing (`sudo apt install -y sshfs`). Only connect trusted workers.

## Development

```bash
git clone https://github.com/realrandolph/hive.git
cd hive
./hive.sh install
```

Build the installer with `bash packaging/build.sh` and run checks with `bash tests/check.sh`. For source-only worker setup, use `bash setup-worker.sh`.

[Changelog](CHANGELOG.md) · [License (AGPL-3.0)](LICENSE)
