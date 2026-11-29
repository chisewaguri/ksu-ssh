## KernelSU SSH

OpenSSH and Rsync for rooted Android phones running KernelSU, APatch, or Magisk.

### v0.30 (2026-11-29)

#### Module
- add Magisk support with CLI symlinks via `/system/bin`, `action.sh` to launch or install KsuWebUIStandalone or WebUI X, and `PATH`-based `busybox` lookup
- support KernelSU hot install so SSH starts right after install without rebooting
- add a dynamic `module.prop` description showing live running/stopped status, port, auth mode, and autostart state, and update the default description

#### WebUI
- speed up `sshd` process scanning during failed `SIGHUP` config rollback and make sure rollback only tracks the daemon that received `SIGHUP`

---

### v0.29 (2026-11-28)

#### Module
- update OpenSSL to 4.1.0, OpenSSH to 10.6p2, and Rsync to 3.5.2
- run everything from `/data/adb/ssh` on KernelSU and APatch with no system mounts
- isolate SSH terminals in a private `devpts` mount
- join the primary mount namespace before starting `sshd` so sessions can reach `/sdcard` and `/storage/emulated/0`
- add `passwd` and Android shadow support (`$6$` SHA-512-crypt and `$1$` MD5-crypt) for `root` and `shell`
- wire `updateJson` in `module.prop` to GitHub Releases

#### WebUI
- add a Material 3 WebUI using KernelSU's local dynamic color and inset stylesheets, with built-in light and dark fallbacks
- manage the SSH service, copy the connect command, edit `root` and `shell` authorized keys, change port and sign-in settings, and edit `sshd_config` with live validation
- reload `sshd` in place with `SIGHUP` when saving settings or config so open sessions stay connected, and roll back automatically if reload fails
- launch `sshd` through `su -c` so it survives closing the root manager, and warn if a running daemon is trapped in an app `uid_N` cgroup
- update the vendored `kernelsu-alt` WebUI bridge to 3.3.0

#### CI
- build module ZIPs for all four architectures and run the full test suite in GitHub Actions

---

### v0.28 (2026-08-29)
- update OpenSSL to 3.6.4
- update OpenSSH to 10.5p1
- update Rsync to 3.5.0

---

### v0.27 (2026-05-09)
- update OpenSSL to 3.6.2
- update OpenSSH to 10.3p1
- update Rsync to 3.4.2
- fix builds with Android NDK newer than r25c

---

Earlier releases are in the Git history and the upstream [MagiskSSH repository](https://gitlab.com/d4rcm4rc/MagiskSSH).
