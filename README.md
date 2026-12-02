# Hive

Use your other computers to run apps without leaving your Linux Mint desktop. Hive opens remote application windows alongside your local apps, rather than showing an entire remote desktop.

## Getting started

You'll need a Linux Mint 22 or newer computer running Cinnamon (the **host**) and a reachable Ubuntu, Debian or WSL2 computer (the **worker**). You need administrator (sudo) access on both.

### 1. Install or upgrade Hive on your host

Copy and paste this single command into a terminal on Linux Mint to download, extract and install the latest published release:

```bash
(tmp=$(mktemp -d) && trap 'rm -rf -- "$tmp"' EXIT && curl -fL https://github.com/realrandolph/hive/releases/latest/download/hive-linux.tar.gz -o "$tmp/hive-linux.tar.gz" && tar -xzf "$tmp/hive-linux.tar.gz" -C "$tmp" && bash "$tmp/hive-linux.run")
```

The command uses a private temporary directory and removes the downloaded installer when finished. Run as your normal user; the installer prompts for sudo when needed. Existing worker registrations are preserved.

Alternatively, for a graphical installation:

Download **`hive-linux.tar.gz`** from the Assets section of the [latest release](https://github.com/realrandolph/hive/releases/latest). Open your Downloads folder in Nemo, right-click the archive and select **Extract Here**. Open the extracted folder if one is created, double-click `hive-linux.run`, and choose **Run** or **Run in Terminal** if prompted.

The installer opens a terminal. Enter your Linux password when prompted (the characters will not appear), wait for the installation result, then press Enter to close the window if prompted.

If double-clicking opens a text editor instead, right-click the extracted installer's folder, select **Open in Terminal**, and run:

```bash
bash hive-linux.run
```

Run as your normal user, not with sudo. The same installer upgrades an existing installation without losing registered workers.

Open a new terminal and check the installation:

```bash
hive --version
```

This prints the installed version. Run `hive --help` for usage instructions.

If Hive isn't found, run `source ~/.bashrc` and try again.

### 2. Set up a worker

Copy the downloaded `hive-linux.tar.gz` to the worker's Linux home folder. On the worker, open a terminal in that folder and run this single command:

```bash
tar -xzf hive-linux.tar.gz && bash hive-linux.run --worker
```

The installer requests your password, prepares the worker and prints the exact command to run on your host.

### 3. Connect and test

Back on your host, run the registration command printed by the worker. For example:

```bash
hive add-worker office 192.168.1.50 alice
```

You may be asked for the worker's login and administrator passwords. Test the connection using your worker's name (here, `office`):

```bash
hive run worker-office xeyes
```

If a small window with two eyes that follow your mouse appears, Hive is working.

## Everyday use

From v1.3.0 onward, run `hive update` as your normal user to upgrade. Hive checks GitHub's stable release tag, rejects downgrades, downloads the versioned archive, and verifies its Sigstore provenance against the expected repository, release workflow, source commit and SHA-256 artifact digest before executing the installer. The isolated verifier uses bundled hash-pinned dependencies and does not need GitHub CLI or authentication. Verification failures abort the update. `hive update --insecure` explicitly bypasses provenance verification but still requires HTTPS and a matching installer version. Use it only if you accept the supply-chain risk. The first manual installation is your trust bootstrap.

Right-click an app in the Cinnamon menu to launch it on a worker. Right-click a file in Nemo and choose **Run on...** to open it on any registered worker or on your own computer. Hive configures these menus automatically.

| Command | Purpose |
| --- | --- |
| `hive add-worker NAME IP [USER]` | Register another computer |
| `hive run worker-office xeyes` | Launch a remote app |
| `hive sync` | Refresh the menus |
| `hive update` | Download and verify the latest stable release, then upgrade |
| `hive update --insecure` | Explicitly skip attestation verification (not recommended) |
| `hive --version` or `hive -v` | Show installed version |
| `hive --help` | Show instructions |

Closing the Hive client or pressing Ctrl+C in the launching terminal stops its remote application and Xpra session. Hive does not detach apps in the background; unexpected network loss also triggers remote shutdown when Xpra detects the disconnect.

Hive hides Xpra’s own session-management tray icon and forwards native application tray icons. Remote MPRIS media players integrate with local media keys and the Cinnamon sound applet. Hive supplies a fallback media tray only when a player is detected and Xpra confirms no native tray window is present. If tray detection is unavailable, media integration still works without a duplicate icon.

Files opened on a worker use a temporary read-only SSHFS mount of the selected file's original containing directory. The remote app can browse neighboring files and subdirectories on demand; Hive does not copy the directory or persist a file cache. The mount is closed with the app or connection. Edits to the original directory are not supported through this read-only share. Existing workers need SSHFS (`sudo apt install -y sshfs`); the host installer installs rclone. No inbound SSH service on the host is needed. Old files left under `/tmp/xpra-files` by earlier versions are not automatically deleted, since they may contain unsaved edits. Only use trusted computers. Installation requires internet access or an APT mirror and may change desktop settings, image-file associations and an Xsession configuration script. WSL2 workers must be reachable over the network; Windows-side networking may require configuration.

## Installing from source

If a release installer is not yet available, run these commands on your host:

```bash
git clone https://github.com/realrandolph/hive.git
cd hive
./hive.sh install
```

On the worker, copy [`setup-worker.sh`](setup-worker.sh) and run `bash setup-worker.sh` instead of the release installer. Continue with step 3.

To build the installer yourself, run `bash packaging/build.sh` from the repository. The release package is `dist/hive-linux.tar.gz`, which preserves executable permissions. Run `bash tests/check.sh` for development checks.

See [CHANGELOG.md](CHANGELOG.md) for version-specific changes.

[AGPL-3.0 license](LICENSE).
