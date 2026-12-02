# Hive

Run Linux applications on another computer and use their windows on your Linux Mint desktop as if they were local. Hive lets you put spare computers, servers, or compatible WSL2 installations to work without switching desktops.

Unlike remote desktop software, Hive opens individual application windows rather than an entire remote desktop. It uses SSH for the connection and Xpra to display the windows.

## Get started

**You need:** a Linux Mint computer with Cinnamon and Nemo 6.2 or newer (Mint 22 or newer), a reachable Ubuntu/Debian Linux or WSL2 worker, and sudo access on both. A worker is simply the computer that runs your applications.

**On your Linux Mint computer:** download `hive-linux.run` from [Releases](https://github.com/realrandolph/hive/releases) when available. In the download folder, run:

```bash
bash hive-linux.run
```

The same command upgrades an existing installation without re-registering workers. Do not run it with `sudo`; it requests privileges when needed.

If no release is available yet, install from source:

```bash
git clone https://github.com/realrandolph/hive.git
cd hive
./hive.sh install
```

Open a new terminal after installation and verify that Hive is available:

```bash
hive --help
```

You should see Hive's command and setup instructions. If the command is not found, run `source ~/.bashrc` and try again, or use `~/.local/bin/hive --help`.

**On the worker:** download or copy [`setup-worker.sh`](setup-worker.sh) to the worker and run it as your normal Linux user:

```bash
bash setup-worker.sh
```

Alternatively, copy the same release installer to the worker and run `bash hive-linux.run --worker`. Either method is a single setup command. The script installs the required software, starts SSH, configures the firewall if needed, and prints the exact registration command for your Mint computer.

**Back on Mint:** run the registration command printed by the worker. It will look something like this:

```bash
hive add-worker office 192.168.1.50 alice
```

Hive connects the computers using SSH. You may be asked for the worker's login and sudo passwords. Test remote application launching:

```bash
hive run worker-office xeyes
```

A small window with two eyes that follow your mouse pointer should appear on your Mint desktop. This confirms that applications can run on the worker and display locally.

## Everyday use

Right-click an application in the Cinnamon menu to find **Run on** your worker. In Nemo, right-click a file and choose **Run on...**, then **Local (Mint)** or any registered worker. Hive configures this submenu automatically. If the menu does not refresh, restart Nemo.

| Command | What it does |
| --- | --- |
| `hive add-worker NAME IP [USER]` | Connect and prepare another computer |
| `hive run worker-office xeyes` | Open an application remotely |
| `hive run worker-office ~/Pictures/photo.jpg` | Copy a file to the worker and open it there |
| `hive sync` | Refresh application and file-manager menu actions |
| `hive --help` | Show command and setup instructions |

If an application is missing, Hive can offer to install it using a supported package manager on the worker. Media controls, tray icons and graphics acceleration depend on the application and worker environment.

## Important to know

Files are copied to the worker, not shared live. Edits made remotely are not automatically copied back. Only register computers you trust. Installation uses sudo, updates desktop shortcuts and Cinnamon's resize-border setting, and worker provisioning may change image-file associations and patch an Xsession script. For WSL2, the Linux environment must already be reachable over the network from Mint; Windows-side networking or firewall configuration may be necessary.

## For developers

`hive.sh` is the command-line entry point; `lib/hive/` contains launch, installation, worker registration, desktop integration and media bridge modules. `setup-worker.sh` prepares a worker and prints its registration command. The old installed commands `run-on-worker` and `sync-worker-actions` remain aliases.

Run `bash packaging/build.sh` to generate `dist/hive-linux.run` and `bash dist/hive-linux.run --check` to verify its contents. Tagged builds publish the installer and SHA-256 checksum to GitHub Releases. Run `bash tests/check.sh` for syntax and basic command checks. Real GUI forwarding requires a configured worker.

Licensed under the [GNU Affero General Public License v3.0](LICENSE).
