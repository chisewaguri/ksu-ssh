# Contributing to KernelSU SSH

## Building from source

You need GNU/Linux x86_64 with GNU Make, `wget`, Python 3, `zip` or `7z`, and Android NDK (r25c or newer).

```sh
git clone https://github.com/chisewaguri/ksu-ssh.git
cd ksu-ssh
export ANDROID_ROOT=/opt/android-ndk
export PATH="$ANDROID_ROOT/toolchains/llvm/prebuilt/linux-x86_64/bin:$PATH"
mkdir build
cd build
make -f ../all_arches.mk -j"$(nproc)" zip ANDROID_ROOT="$ANDROID_ROOT"
```

The module ZIP lands in `build/`. Point `ANDROID_ROOT` at your local NDK folder if it lives somewhere else.

## WebUI and controller

The WebUI is plain HTML, CSS, and JavaScript in [module_data/webroot/](module_data/webroot/), with no build step and no remote fetches. `style.css` imports `https://mui.kernelsu.org/internal/insets.css` and `colors.css`, which KernelSU's WebView serves locally for safe-area insets and Material You colors. Built-in light and dark tokens apply everywhere else, and `prefers-reduced-transparency` switches the bottom bar to an opaque surface.

[vendor/kernelsu.js](module_data/webroot/vendor/kernelsu.js) wraps `ksu` from `kernelsu-alt` 3.3.0. Always invoke `/data/adb/ssh/bin/ksu-ssh-webui` with `exec()` and single-quoted arguments. Never use `spawn()`, because it strips stdout newlines and merges response lines. The WebUI never reads or sets account passwords.

### Controller commands

```text
state
service start|stop|restart
keys list|add|delete root|shell
settings get
settings set autostart|port|password-auth|root-login value
config get
config save BASE64_CONFIG [BASE64_EXPECTED_BASE]
sync-description
```

Unknown commands, bad values, and extra arguments write an error to stderr and exit nonzero. Key and config payloads use base64. Responses are tab-separated records (`state`, `port`, `address`, `app-bound`, `key`, `autostart`, `password-auth`, `root-login`, `config`), with user-supplied text encoded in base64.

### Service lifecycle and file writes

`state` checks the running `sshd` PID against the installed `sshd` binary (reading `PidFile`, the last started `PidFile`, `/data/ssh/sshd.pid`, `sshd_config.bak`, and a `/proc` scan while skipping `-t`, `-T`, and `-G` invocations). It reads the live listening address and port from `/proc/<pid>/fd` and `/proc/<pid>/net/tcp*` (falling back to `ListenAddress` or `Port`), finds the local IPv4 address via `ip` or `ifconfig`, and checks `/proc/<pid>/cgroup` for a `uid_N` segment to report `app-bound` as `0`, `1`, or `unknown`.

Manager WebUI shells run inside the manager app's `uid_N` cgroup, which Android kills when the app closes. `service start` and `service restart` launch `/data/adb/ssh/usr/libexec/ssh-core/sshd-private-devpts opensshd.init start` through `su -c` so `sshd` leaves the app cgroup and keeps its private `devpts`, then wait until `sshd` binds a listening socket. `service stop` and `service restart` verify each listener against the installed `sshd` binary before stopping it (falling back to `SIGKILL` if `SIGTERM` times out), rather than calling `opensshd.init stop`. Never call `opensshd.init restart` or start `opensshd.init` directly.

Config reads prefer `sshd -T` so `Include` files match what `sshd` enforces. `settings set` inserts directives before the first `Include` or `Match`. OpenSSH treats `Port` as additive, so a `Port` inside an `Include` file stays active alongside a WebUI `Port` setting.

Config writes hold a kernel `flock` lock on `/data/ssh/sshd_config.lock` (via `flock` or `busybox flock` from `PATH` or the manager's bin directory), verify the optional expected base inside the lock, create a host key if none exists before running `sshd -t`, back up the old file to `sshd_config.bak`, and move the new file into place with mode `0600`. When `sshd` is running, the controller sends `SIGHUP` to reload it in place and waits for new listening sockets. If `sshd` exits or fails to rebind, the controller restores `sshd_config.bak`, restarts `sshd` if needed, and returns an error.

Key writes hold a root-owned `flock` lock, reject symlinks along the user's `.ssh` path, keep `/data/ssh/shell` owned by `0:2000` (`0750` and `0640`) so `shell` cannot change it, validate one key per request with `ssh-keygen -lf`, reject duplicate fingerprints even with key options, strip `\r`, and fix permissions before replacing `authorized_keys`.

## Tests

Run all host tests from the repository root:

```sh
sh tests/test-webui-controller.sh
sh tests/test-webui-static.sh
sh tests/test-passwd.sh
sh tests/test-password-crypt.sh
sh tests/test-uninstall-links.sh
sh tests/test-private-devpts.sh
node tests/test-webui-bridge.mjs
node tests/test-webui-app.mjs stale
node tests/test-webui-app.mjs concurrent
node tests/test-webui-app.mjs state
```

These tests use temp directories, stub commands, and a mock `ksu` bridge. They do not replace on-device testing for NDK binaries, cgroup survival after closing the root manager, or WebView rendering.

## Updating bundled software

OpenSSL and Rsync versions live in [openssl.mk](openssl.mk) and [rsync.mk](rsync.mk). After bumping a version, refresh its checksum:

```sh
make -f all_arches.mk update_openssl_with_tofu
make -f all_arches.mk update_rsync_with_tofu
```

For OpenSSH, port the patch in [patches/](patches/) to the new release, update [openssh.mk](openssh.mk), and build all four architectures. For a release, update `version` and `versionCode` in [module_data/module.prop](module_data/module.prop), update [update.json](update.json), update the versions in [README.md](README.md), and add notes to [CHANGELOG.md](CHANGELOG.md). Always build release ZIPs from clean `build` and `src` directories.

## Submitting changes

Fork the repository, work on a branch, and open a pull request. Keep unrelated changes separate, and note which tests you ran and what you could not verify on a phone.
