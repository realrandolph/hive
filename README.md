# Hive

Use your other computers to run apps without leaving your Linux Mint desktop. Hive opens remote application windows alongside your local apps, rather than showing an entire remote desktop.

## Getting started

You'll need a Linux Mint 22 or newer computer running Cinnamon (the **host**) and a reachable Ubuntu, Debian or WSL2 computer (the **worker**). You need administrator (sudo) access on both.

### 1. Install Hive on your host

Download `hive-linux.tar.gz` from [Releases](https://github.com/realrandolph/hive/releases/latest). Right-click the archive, choose **Extract Here**, then double-click `hive-linux.run` and choose **Run** if prompted. A terminal opens, shows progress and stays open with the result.

If your file manager is configured to display scripts instead of running them, open a terminal in the extracted folder and run:

```bash
bash hive-linux.run
```

This also upgrades an existing installation while keeping your registered workers. Run it as your normal user, not with sudo.

Open a new terminal and check that Hive is installed:

```bash
hive --help
```

If Hive isn't found, run `source ~/.bashrc` and try again.

### 2. Set up a worker

Copy the extracted `hive-linux.run` to the worker and run:

```bash
bash hive-linux.run --worker
```

That's it. The installer sets up the worker and prints the command to register it on your host.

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

Right-click an app in the Cinnamon menu to launch it on a worker. Right-click a file in Nemo and choose **Run on...** to open it on any registered worker or on your own computer. Hive configures these menus automatically.

| Command | Purpose |
| --- | --- |
| `hive add-worker NAME IP [USER]` | Register another computer |
| `hive run worker-office xeyes` | Launch a remote app |
| `hive sync` | Refresh the menus |
| `hive --help` | Show instructions |

Files opened on a worker are copied there; changes are not automatically copied back. Only use trusted computers. Installation requires internet access or an APT mirror and may change desktop settings, image-file associations and an Xsession configuration script. WSL2 workers must be reachable over the network; Windows-side networking may require configuration.

## Installing from source

If a release installer is not yet available, run these commands on your host:

```bash
git clone https://github.com/realrandolph/hive.git
cd hive
./hive.sh install
```

On the worker, copy [`setup-worker.sh`](setup-worker.sh) and run `bash setup-worker.sh` instead of the release installer. Continue with step 3.

To build the installer yourself, run `bash packaging/build.sh` from the repository. The outputs are `dist/hive-linux.tar.gz` (preserves executable permissions) and `dist/hive-linux.run`. Run `bash tests/check.sh` for development checks.

[AGPL-3.0 license](LICENSE).
