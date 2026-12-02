# Changelog

## v1.3.0

- Add `hive update` with fail-closed Sigstore attestation verification, no GitHub CLI dependency, and stable-version checks.
- Add explicit `hive update --insecure` override for HTTPS-only updates.
- Publish and independently verify SLSA build provenance for new release archives.

## v1.2.1

- Fix compatibility with distribution-packaged rclone while retaining read-only and symlink restrictions.
- Test the real SFTP transport using Ubuntu 24.04's rclone package.

## v1.2.0

- Mount the original host directory temporarily over SSHFS, allowing remote apps to browse neighboring files on demand.
- Replace persistent copies with read-only shares cleaned up on app exit or disconnect.
- Add rclone on the host and SSHFS on the worker. Existing workers need `sudo apt install -y sshfs`.

## v1.1.2

- Stop remote applications and Xpra sessions when the local client closes or Ctrl+C is pressed.
- Terminate the application process group and clean up the local media bridge.

## v1.1.1

- Hide Xpra's session tray while preserving native remote application icons.
- Keep local MPRIS integration and show a synthetic media tray only when no native tray is detected and its absence can be confirmed.

## v1.1.0

- Tie media and tray bridges to successful Xpra launches and clean them up when the client or application exits.
- Restrict media controls to the detected remote player and scope Quit to its session.

## v1.0.6

- Add `hive --version` and `hive -v` to report the installed version.

## v1.0.5

- Fix remote launch failures caused by Xpra's nested SSH shell quoting.

## v1.0.4

- Fix Nemo crashes by generating native action filenames and migrating existing action IDs.

## v1.0.3

- Align CLI help with the packaged installer and worker setup instructions.

## v1.0.2

- Simplify distribution to one installer archive with clear setup instructions.

## v1.0.1

- Preserve installer executable permissions and show installation progress.

## v1.0.0

- Initial release: organize Hive into modules and provide a packaged installer and getting-started guide.
