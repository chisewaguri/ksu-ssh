#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=${TMPDIR:-/tmp}/ksu-ssh-webui-$$
trap '[ -z "${service_pid:-}" ] || kill "$service_pid" 2>/dev/null || true; if [ -f "$tmp/started-pids" ]; then while read -r p; do kill "$p" 2>/dev/null || true; done < "$tmp/started-pids"; fi; rm -rf "$tmp"' EXIT HUP INT TERM

data=$tmp/data
core=$tmp/core
module=$tmp/module
bin=$tmp/bin
log=$tmp/service.log
proc=$tmp/proc
mkdir -p "$proc" "$data/root/.ssh" "$data/shell/.ssh" "$core" "$module" "$bin"
: > "$data/root/.ssh/authorized_keys"
: > "$data/shell/.ssh/authorized_keys"

cat > "$data/sshd_config" <<'EOF'
Port 22
PasswordAuthentication yes
PermitRootLogin prohibit-password
Subsystem sftp internal-sftp
EOF

cat > "$module/module.prop" <<'EOF'
id=ksu-ssh
name=KernelSU SSH
version=v0.29
versionCode=29
description=Native OpenSSH server and Rsync with root shell, SFTP, and WebUI
EOF

cat > "$bin/sshd" <<'EOF'
#!/bin/sh
config=
while [ "$#" -gt 0 ]; do
    [ "$1" = -f ] && { config=$2; shift 2; continue; }
    shift
done
grep -q '^InvalidDirective ' "$config" && exit 1
[ -z "${SSH_TEST_VALIDATE_MARKER:-}" ] || {
    touch "$SSH_TEST_VALIDATE_MARKER"
    sleep 1
}
exit 0
EOF

cat > "$module/opensshd.init" <<EOF
#!/bin/sh
echo "init \$1" >> "$log"
[ "\$1" != status ] || exit 1
if [ "\$1" = start ] && [ -z "\${SSH_TEST_START_FAIL:-}" ]; then
    sleep 30 &
    started_pid=\$!
    printf '%s\n' "\$started_pid" >> "$tmp/started-pids"
    pf=\${SSH_TEST_START_PIDFILE:-$data/sshd.pid}
    printf '%s\n' "\$started_pid" > "\$pf"
    mkdir -p "$proc/\$started_pid"
    readlink -f "$bin/sshd" > "$proc/\$started_pid/exe"
    if [ -n "\${SSH_TEST_START_UNBOUND:-}" ]; then
        mkdir -p "$proc/\$started_pid/fd" "$proc/\$started_pid/net"
        printf '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode\n' > "$proc/\$started_pid/net/tcp"
    fi
fi
EOF

cat > "$bin/private-devpts" <<EOF
#!/bin/sh
echo "launcher \$*" >> "$log"
exec "\$@"
EOF
cat > "$bin/su" <<EOF
#!/bin/sh
[ "\$1" = -c ] || exit 1
echo "su \$2" >> "$log"
exec sh -c "\$2"
EOF
cat > "$bin/ip" <<'EOF'
#!/bin/sh
case "$*" in
    "-4 route get 1.1.1.1") [ -n "${SSH_TEST_NO_ROUTE:-}" ] || echo "1.1.1.1 via 192.168.1.1 dev wlan0 src 192.168.1.42 uid 0" ;;
    "-4 addr show") printf '    inet 127.0.0.1/8 scope host lo\n    inet 10.0.0.7/24 brd 10.0.0.255 scope global wlan0\n' ;;
esac
EOF
cat > "$bin/awk" <<'EOF'
#!/bin/sh
echo "unexpected awk invocation: $*" >&2
exit 127
EOF
chmod 755 "$bin/awk" "$bin/sshd" "$bin/private-devpts" "$bin/su" "$bin/ip" "$module/opensshd.init"

real_readlink=$(command -v readlink)
cat > "$bin/readlink" <<EOF
#!/bin/sh
case "\$1" in
    "$proc"/*/exe) cat "\$1" ;;
    *) exec "$real_readlink" "\$@" ;;
esac
EOF
chmod 755 "$bin/readlink"

controller=$root/module_data/common/ksu-ssh-webui
run() {
    PATH="$bin:$PATH" \
    SSH_DATA_DIR=$data \
    SSH_CORE_DIR=$core \
    SSH_MODULE_DIR=$module \
    SSH_SSHD_BIN=$bin/sshd \
    SSH_KEYGEN_BIN=$(command -v ssh-keygen) \
    SSH_OPENSSL_BIN=$(command -v openssl) \
    SSH_PRIVATE_DEVPTS=$bin/private-devpts \
    SSH_PID_FILE=${SSH_PID_FILE-$data/sshd.pid} \
    SSH_IP_BIN=${SSH_IP_BIN:-$bin/ip} \
    SSH_IFCONFIG_BIN=${SSH_IFCONFIG_BIN:-} \
    SSH_SU_BIN=${SSH_SU_BIN:-$bin/su} \
    SSH_PROC_DIR=$proc \
    SSH_TEST_NO_ROUTE=${SSH_TEST_NO_ROUTE:-} \
    SSH_ROOT_UID=$(id -u) SSH_ROOT_GID=$(id -g) \
    SSH_SHELL_UID=$(id -u) SSH_SHELL_GID=$(id -g) \
    SSH_TEST_VALIDATE_MARKER=${SSH_TEST_VALIDATE_MARKER:-} \
    SSH_TEST_START_PIDFILE=${SSH_TEST_START_PIDFILE:-} \
    sh "$controller" "$@"
}

expect_fail() {
    if "$@" >/dev/null 2>&1; then
        echo "expected failure: $*" >&2
        exit 1
    fi
}

assert_mode() {
	case $(uname -s) in
		MINGW*|MSYS*) return ;;
	esac
	[ "$(stat -c %a "$1")" = "$2" ]
}

encode() {
    printf '%s' "$1" | openssl enc -base64 -A
}

keybase=$tmp/test-key
ssh-keygen -q -t ed25519 -N '' -C pixel-laptop -f "$keybase"
key=$(cat "$keybase.pub")
encoded=$(encode "$key")
secondbase=$tmp/second-key
ssh-keygen -q -t ed25519 -N '' -C tablet -f "$secondbase"
second=$(cat "$secondbase.pub")
second_encoded=$(encode "$second")

service_pid=
state=$(run state)
printf '%s\n' "$state" | grep -q '^state	stopped$'
printf '%s\n' "$state" | grep -q '^address	192.168.1.42$'
state=$(SSH_TEST_NO_ROUTE=1 run state)
printf '%s\n' "$state" | grep -q '^address	10.0.0.7$'
sleep 30 &
service_pid=$!
printf '%s\n' "$service_pid" > "$data/sshd.pid"
mkdir -p "$proc/$service_pid"
readlink -f "$bin/sshd" > "$proc/$service_pid/exe"
state=$(run state)
printf '%s\n' "$state" | grep -q '^state	running$'
printf '%s\n' "$state" | grep -q '^app-bound	unknown$'
mkdir -p "$proc/$service_pid"
printf '0::/apps/uid_10293/pid_4000\n' > "$proc/$service_pid/cgroup"
state=$(run state)
printf '%s\n' "$state" | grep -q '^app-bound	1$'
printf '0::/\n' > "$proc/$service_pid/cgroup"
state=$(run state)
printf '%s\n' "$state" | grep -q '^app-bound	0$'
printf '4:memory:/apps\n3:cpuset:/top-app\n2:cpu:/top-app\n0::/\n' > "$proc/$service_pid/cgroup"
state=$(run state)
printf '%s\n' "$state" | grep -q '^app-bound	0$'
printf '4:memory:/uid_10293/pid_4000\n0::/\n' > "$proc/$service_pid/cgroup"
state=$(run state)
printf '%s\n' "$state" | grep -q '^app-bound	1$'
rm "$proc/$service_pid/exe"
printf /not/sshd > "$proc/$service_pid/exe"
state=$(run state)
printf '%s\n' "$state" | grep -q '^state	stopped$'
kill "$service_pid"
wait "$service_pid" 2>/dev/null || true
service_pid=
state=$(run state)
printf '%s\n' "$state" | grep -q '^state	stopped$'
printf 'not-a-pid\n' > "$data/sshd.pid"
state=$(run state)
printf '%s\n' "$state" | grep -q '^state	stopped$'

expect_fail run keys list nobody
expect_fail run keys add root "$(encode 'not a public key')"
expect_fail run keys add root "$(encode "$key
$second")"
[ ! -s "$data/root/.ssh/authorized_keys" ]
run keys add root "$encoded"
expect_fail run keys add root "$encoded"
chmod 666 "$data/root/.ssh/authorized_keys"
run keys add root "$second_encoded"
list=$(run keys list root)
printf '%s\n' "$list" | grep -q '^key	'
printf '%s\n' "$list" | head -n 1 | cut -f3 | openssl enc -d -base64 -A | grep -q 'SHA256:'
[ "$(wc -l < "$data/root/.ssh/authorized_keys" | tr -d ' ')" = 2 ]
assert_mode "$data/root/.ssh/authorized_keys" 600
run keys delete root "$encoded"
grep -Fqx "$second" "$data/root/.ssh/authorized_keys"
! grep -Fqx "$key" "$data/root/.ssh/authorized_keys"
run keys delete root "$second_encoded"
[ ! -s "$data/root/.ssh/authorized_keys" ]
run keys add shell "$encoded"
assert_mode "$data/shell/.ssh/authorized_keys" 640
run keys delete shell "$encoded"

# Missing trailing newline in authorized_keys must not corrupt an appended key.
printf '%s' "$key" > "$data/root/.ssh/authorized_keys"
run keys add root "$second_encoded"
list=$(run keys list root)
[ "$(printf '%s\n' "$list" | grep -c '^key	')" = 2 ]
[ "$(wc -l < "$data/root/.ssh/authorized_keys" | tr -d ' ')" = 2 ]
run keys delete root "$encoded"
run keys delete root "$second_encoded"

# CRLF authorized_keys entries must both list and delete cleanly.
printf '%s\r\n' "$key" > "$data/root/.ssh/authorized_keys"
crlf_list=$(run keys list root)
crlf_encoded=$(printf '%s\n' "$crlf_list" | head -n 1 | cut -f2)
[ -n "$crlf_encoded" ]
run keys delete root "$crlf_encoded"
[ ! -s "$data/root/.ssh/authorized_keys" ]

# Option-prefixed keys must still be rejected as duplicates by fingerprint.
opt_key="command=\"/bin/true\",no-pty $key"
run keys add root "$(encode "$opt_key")"
expect_fail run keys add root "$encoded"
expect_fail run keys add root "$(encode "no-port-forwarding $key")"
run keys delete root "$(encode "$opt_key")"
[ ! -s "$data/root/.ssh/authorized_keys" ]

# Reject symlinks under a user's .ssh directory before reading or writing.
case $(uname -s) in
	MINGW*|MSYS*) ;;
	*)
		outside_file=$tmp/outside-target
		printf 'untouched\n' > "$outside_file"
		rm -f "$data/shell/.ssh/authorized_keys"
		ln -s "$outside_file" "$data/shell/.ssh/authorized_keys"
		expect_fail run keys list shell
		expect_fail run keys add shell "$encoded"
		expect_fail run keys delete shell "$encoded"
		[ "$(cat "$outside_file")" = untouched ]
		rm -f "$data/shell/.ssh/authorized_keys"
		: > "$data/shell/.ssh/authorized_keys"

		outside_dir=$tmp/outside-dir
		mkdir -p "$outside_dir"
		rm -rf "$data/shell/.ssh"
		ln -s "$outside_dir" "$data/shell/.ssh"
		expect_fail run keys list shell
		expect_fail run keys add shell "$encoded"
		[ ! -e "$outside_dir/authorized_keys" ]
		rm -f "$data/shell/.ssh"
		mkdir -p "$data/shell/.ssh"
		: > "$data/shell/.ssh/authorized_keys"
		;;
esac

settings=$(run settings get)
printf '%s\n' "$settings" | grep -q '^autostart	1$'
printf '%s\n' "$settings" | grep -q '^port	22$'
printf '%s\n' "$settings" | grep -q '^password-auth	1$'
printf '%s\n' "$settings" | grep -q '^root-login	keys$'

expect_fail run settings set port 0
expect_fail run settings set port 65536
run settings set autostart 0
[ -f "$data/no-autostart" ]
run settings set autostart 1
[ ! -e "$data/no-autostart" ]
run settings set port 2222
run settings set password-auth 0
grep -q '^PasswordAuthentication no$' "$data/sshd_config"
run settings set password-auth 1
grep -q '^PasswordAuthentication yes$' "$data/sshd_config"
run settings set root-login disabled
grep -q '^PermitRootLogin no$' "$data/sshd_config"
run settings set root-login keys
grep -q '^PermitRootLogin prohibit-password$' "$data/sshd_config"
run settings set root-login password
grep -q '^Port 2222$' "$data/sshd_config"
grep -q '^PasswordAuthentication yes$' "$data/sshd_config"
grep -q '^PermitRootLogin yes$' "$data/sshd_config"
[ -f "$data/sshd_config.bak" ]

config_record=$(run config get)
[ "$(printf '%s\n' "$config_record" | cut -f1)" = config ]
printf '%s\n' "$config_record" | cut -f2 | openssl enc -d -base64 -A | grep -q '^Port 2222$'
before=$(cat "$data/sshd_config")
before_inode=$(stat -c %i "$data/sshd_config")
expect_fail run config save "$(encode 'InvalidDirective yes')"
[ "$(cat "$data/sshd_config")" = "$before" ]
run config save "$(encode 'Port 2200
PasswordAuthentication yes
PermitRootLogin no')"
grep -q '^Port 2200$' "$data/sshd_config"
[ "$(stat -c %i "$data/sshd_config")" != "$before_inode" ]
base_config=$(cat "$data/sshd_config")
run config save "$(encode 'Port 2201
PasswordAuthentication yes
PermitRootLogin no')" "$(encode "$base_config")"
grep -q '^Port 2201$' "$data/sshd_config"
expect_fail run config save "$(encode 'Port 2202
PasswordAuthentication yes
PermitRootLogin no')" "$(encode "$base_config")"
grep -q '^Port 2201$' "$data/sshd_config"

# Stale default pidfile pointing to an unrelated process must never be killed.
sleep 30 &
unrelated_pid=$!
printf '%s\n' "$unrelated_pid" > "$data/sshd.pid"
mkdir -p "$proc/$unrelated_pid"
printf /not/sshd > "$proc/$unrelated_pid/exe"
run service stop
kill -0 "$unrelated_pid" 2>/dev/null || {
    echo "service stop killed an unrelated process from a stale pidfile" >&2
    exit 1
}
kill "$unrelated_pid" 2>/dev/null || true
wait "$unrelated_pid" 2>/dev/null || true
rm -f "$data/sshd.pid"

run service restart
grep -q "^su exec '$bin/private-devpts' '$module/opensshd.init' start$" "$log"
if grep -q '^init stop$' "$log"; then
    echo "stop called unverified opensshd.init stop" >&2
    exit 1
fi
grep -q '^launcher .*opensshd.init start$' "$log"
if grep -q '^init restart$' "$log"; then
    echo "restart bypassed private devpts" >&2
    exit 1
fi
: > "$log"
SSH_SU_BIN=$tmp/missing-su run service start
grep -q '^launcher .*opensshd.init start$' "$log"
if grep -q '^su ' "$log"; then
    echo "missing su was used" >&2
    exit 1
fi
run service stop

# service start must fail if init returns 0 without leaving a live sshd listener.
expect_fail env SSH_TEST_START_FAIL=1 PATH="$bin:$PATH" \
    SSH_DATA_DIR=$data SSH_CORE_DIR=$core SSH_MODULE_DIR=$module \
    SSH_SSHD_BIN=$bin/sshd SSH_KEYGEN_BIN=$(command -v ssh-keygen) \
    SSH_OPENSSL_BIN=$(command -v openssl) SSH_PRIVATE_DEVPTS=$bin/private-devpts \
    SSH_PID_FILE=$data/sshd.pid SSH_IP_BIN=$bin/ip SSH_SU_BIN=$bin/su \
    SSH_PROC_DIR=$proc SSH_ROOT_UID=$(id -u) SSH_ROOT_GID=$(id -g) \
    SSH_SHELL_UID=$(id -u) SSH_SHELL_GID=$(id -g) \
    sh "$controller" service start

# service start must fail if init spawns an sshd process that never binds a listening socket.
expect_fail env SSH_TEST_START_UNBOUND=1 PATH="$bin:$PATH" \
    SSH_DATA_DIR=$data SSH_CORE_DIR=$core SSH_MODULE_DIR=$module \
    SSH_SSHD_BIN=$bin/sshd SSH_KEYGEN_BIN=$(command -v ssh-keygen) \
    SSH_OPENSSL_BIN=$(command -v openssl) SSH_PRIVATE_DEVPTS=$bin/private-devpts \
    SSH_PID_FILE=$data/sshd.pid SSH_IP_BIN=$bin/ip SSH_SU_BIN=$bin/su \
    SSH_PROC_DIR=$proc SSH_ROOT_UID=$(id -u) SSH_ROOT_GID=$(id -g) \
    SSH_SHELL_UID=$(id -u) SSH_SHELL_GID=$(id -g) \
    sh "$controller" service start
run service stop

run settings set root-login keys
marker=$tmp/validation-started
SSH_TEST_VALIDATE_MARKER=$marker run settings set password-auth 0 > "$tmp/first-write.log" &
first_write=$!
attempts=0
while [ ! -f "$marker" ]; do
    [ "$attempts" -lt 500 ] || { echo 'validation did not start' >&2; exit 1; }
    attempts=$((attempts + 1))
    sleep 0.01
done
run settings set root-login disabled
wait "$first_write"
grep -q '^PasswordAuthentication no$' "$data/sshd_config"
grep -q '^PermitRootLogin no$' "$data/sshd_config" || {
    echo 'concurrent settings update was lost' >&2
    exit 1
}

# Ensure host key was created on demand before sshd -t ran.
[ -f "$data/ssh_host_ed25519_key" ]
assert_mode "$data/ssh_host_ed25519_key" 600

# Empty sshd_config with empty expected base must still be saveable.
saved_cfg=$(cat "$data/sshd_config")
: > "$data/sshd_config"
run config save "$(encode "$saved_cfg")" ""
[ "$(cat "$data/sshd_config")" = "$saved_cfg" ]

# Include directive: settings set must place override before Include so OpenSSH honors it.
printf 'PasswordAuthentication yes\n' > "$data/extra.conf"
printf 'Include %s\nPort 2201\nPasswordAuthentication yes\nPermitRootLogin no\n' "$data/extra.conf" > "$data/sshd_config"
run settings set password-auth 0
first_pw_line=$(grep -n '^PasswordAuthentication no$' "$data/sshd_config" | head -n 1 | cut -d: -f1)
first_inc_line=$(grep -n '^Include ' "$data/sshd_config" | head -n 1 | cut -d: -f1)
[ "$first_pw_line" -lt "$first_inc_line" ] || {
    echo 'PasswordAuthentication was not inserted before Include' >&2
    exit 1
}
if command -v sshd >/dev/null 2>&1; then
    real_sshd=$(command -v sshd)
    if "$real_sshd" -T -f "$data/sshd_config" -o "HostKey=$data/ssh_host_ed25519_key" >/dev/null 2>&1; then
        "$real_sshd" -T -f "$data/sshd_config" -o "HostKey=$data/ssh_host_ed25519_key" |
            grep -iqx 'passwordauthentication no' || {
                echo 'real sshd -T still saw PasswordAuthentication yes across Include' >&2
                exit 1
            }
        # Also prove settings get reads Include-overridden values via sshd -T.
        cat > "$bin/real-sshd-wrap" <<EOF
#!/bin/sh
exec "$real_sshd" -o "HostKey=$data/ssh_host_ed25519_key" "\$@"
EOF
        chmod 755 "$bin/real-sshd-wrap"
        printf 'Include %s\nPort 2201\nPasswordAuthentication no\nPermitRootLogin no\n' "$data/extra.conf" > "$data/sshd_config"
        inc_settings=$(SSH_SSHD_BIN="$bin/real-sshd-wrap" PATH="$bin:$PATH" \
            SSH_DATA_DIR=$data SSH_CORE_DIR=$core SSH_MODULE_DIR=$module \
            SSH_KEYGEN_BIN=$(command -v ssh-keygen) SSH_OPENSSL_BIN=$(command -v openssl) \
            SSH_PRIVATE_DEVPTS=$bin/private-devpts SSH_PID_FILE=$data/sshd.pid \
            SSH_IP_BIN=$bin/ip SSH_SU_BIN=$bin/su SSH_PROC_DIR=$proc \
            SSH_ROOT_UID=$(id -u) SSH_ROOT_GID=$(id -g) \
            SSH_SHELL_UID=$(id -u) SSH_SHELL_GID=$(id -g) \
            sh "$controller" settings get)
        printf '%s\n' "$inc_settings" | grep -q '^password-auth	1$' || {
            echo 'settings get ignored Include-overridden PasswordAuthentication yes' >&2
            exit 1
        }
    fi
fi

# Kernel flock recovery (SIGKILLed holder + concurrent writers).
rm -rf "$data/sshd_config.lock"
sh -c 'exec 9>"$1"; flock -x 9; exec sleep 30' _ "$data/sshd_config.lock" &
holder_pid=$!
sleep 0.1
kill -9 "$holder_pid" 2>/dev/null || true
wait "$holder_pid" 2>/dev/null || true
run settings set password-auth 0 &
race_a=$!
run settings set root-login disabled &
race_b=$!
wait "$race_a"
wait "$race_b"
grep -q '^PasswordAuthentication no$' "$data/sshd_config" || {
    echo 'concurrent flock write lost password-auth update' >&2
    exit 1
}
grep -q '^PermitRootLogin no$' "$data/sshd_config" || {
    echo 'concurrent flock write lost root-login update' >&2
    exit 1
}
run settings set port 2204
grep -q '^Port 2204$' "$data/sshd_config"

# Non-listener sshd -T / -Tq processes must not be treated as a running daemon.
sleep 30 &
dump_pid=$!
mkdir -p "$proc/$dump_pid"
readlink -f "$bin/sshd" > "$proc/$dump_pid/exe"
for dump_flag in -T -Tq -qT; do
    printf '%s\0%s\0-f\0%s\0' "$bin/sshd" "$dump_flag" "$data/sshd_config" > "$proc/$dump_pid/cmdline"
    dump_state=$(SSH_PID_FILE= run state)
    printf '%s\n' "$dump_state" | grep -q '^state	stopped$' || {
        echo "state treated sshd $dump_flag as a running listener" >&2
        exit 1
    }
done
# Grouped value-taking flag (-qE -- -T): -- is the log path, not end of options.
printf '%s\0-qE\0--\0-T\0-f\0%s\0' "$bin/sshd" "$data/sshd_config" > "$proc/$dump_pid/cmdline"
dump_state=$(SSH_PID_FILE= run state)
printf '%s\n' "$dump_state" | grep -q '^state	stopped$' || {
    echo 'state treated sshd -qE -- -T as a running listener' >&2
    exit 1
}
kill "$dump_pid" 2>/dev/null || true
wait "$dump_pid" 2>/dev/null || true
rm -rf "$proc/$dump_pid"

# Explicit ListenAddress port overrides Port; live /proc TCP_LISTEN port beats an occupied first address.
printf 'ListenAddress 127.0.0.1:2244\nListenAddress 127.0.0.1:2255\n' >> "$data/sshd_config"
la_state=$(run state)
printf '%s\n' "$la_state" | grep -q '^port	2244$' || {
    echo 'state ignored explicit ListenAddress port' >&2
    exit 1
}
sleep 30 &
bound_pid=$!
printf '%s\n' "$bound_pid" > "$data/sshd.pid"
mkdir -p "$proc/$bound_pid/fd" "$proc/$bound_pid/net"
readlink -f "$bin/sshd" > "$proc/$bound_pid/exe"
ln -s 'socket:[55554]' "$proc/$bound_pid/fd/3"
ln -s 'socket:[55555]' "$proc/$bound_pid/fd/4"
cat > "$proc/$bound_pid/net/tcp" <<'EOF'
  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
   0: 0100007F:08C4 00000000:0000 0A 00000000:00000000 00:00000000 00:00000000     0        0 55554 1 0 100 0 0 10 0
   1: 2A01A8C0:08CF 00000000:0000 0A 00000000:00000000 00:00000000 00:00000000     0        0 55555 1 0 100 0 0 10 0
EOF
bound_state=$(run state)
printf '%s\n' "$bound_state" | grep -q '^address	192\.168\.1\.42$' || {
    echo 'state did not preserve matching LAN address' >&2
    exit 1
}
printf '%s\n' "$bound_state" | grep -q '^port	2255$' || {
    echo 'state paired 192.168.1.42 with loopback port 2244 instead of 2255' >&2
    exit 1
}
cat > "$proc/$bound_pid/net/tcp" <<'EOF'
  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
   0: 0700000A:08CF 00000000:0000 0A 00000000:00000000 00:00000000 00:00000000     0        0 55555 1 0 100 0 0 10 0
EOF
other_state=$(run state)
printf '%s\n' "$other_state" | grep -q '^address	10\.0\.0\.7$' || {
    echo 'state paired unbound 192.168.1.42 with 10.0.0.7 listener port' >&2
    exit 1
}
printf '%s\n' "$other_state" | grep -q '^port	2255$'
# Settings port must report the explicit ListenAddress port and refuse to silently edit Port.
la_settings=$(run settings get)
printf '%s\n' "$la_settings" | grep -q '^port	2244$' || {
    echo 'settings get did not reflect explicit ListenAddress port' >&2
    exit 1
}
expect_fail run settings set port 2299
# IPv6-only wildcard listener must not advertise IPv4 192.168.1.42; IPv4 loopback beats IPv6 wildcard.
rm -f "$proc/$bound_pid/net/tcp"
cat > "$proc/$bound_pid/net/tcp6" <<'EOF'
  sl  local_address                         remote_address                        st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
   0: 00000000000000000000000000000000:08DA 00000000000000000000000000000000:0000 0A 00000000:00000000 00:00000000 00:00000000     0        0 55555 1 0 100 0 0 10 0
EOF
v6_state=$(run state)
printf '%s\n' "$v6_state" | grep -q '^address	::1$' || {
    echo 'IPv6-only listener advertised IPv4 address instead of ::1' >&2
    exit 1
}
printf '%s\n' "$v6_state" | grep -q '^port	2266$'
cat > "$proc/$bound_pid/net/tcp" <<'EOF'
  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
   0: 0100007F:08C4 00000000:0000 0A 00000000:00000000 00:00000000 00:00000000     0        0 55554 1 0 100 0 0 10 0
EOF
mix_state=$(run state)
printf '%s\n' "$mix_state" | grep -q '^address	127\.0\.0\.1$' || {
    echo 'IPv6 wildcard beat working IPv4 loopback listener' >&2
    exit 1
}
printf '%s\n' "$mix_state" | grep -q '^port	2244$'
kill "$bound_pid" 2>/dev/null || true
wait "$bound_pid" 2>/dev/null || true
rm -rf "$proc/$bound_pid" "$data/sshd.pid"
sed -i '/^ListenAddress /d' "$data/sshd_config"

# ifconfig fallback when ip is absent on Android 7-9.
cat > "$bin/ifconfig" <<'EOF'
#!/bin/sh
printf 'lo        Link encap:Local Loopback\n          inet addr:127.0.0.1  Mask:255.0.0.0\nwlan0     Link encap:Ethernet\n          inet addr:10.0.0.9  Bcast:10.0.0.255  Mask:255.255.255.0\n'
EOF
chmod 755 "$bin/ifconfig"
if_state=$(SSH_IP_BIN=$tmp/missing-ip SSH_IFCONFIG_BIN=$bin/ifconfig run state)
printf '%s\n' "$if_state" | grep -q '^address	10.0.0.9$'

# Quoted PidFile, automatic SIGHUP reload on save, and changed PidFile.
custom_pid_file=$data/custom-sshd.pid
next_pid_file=$data/next-sshd.pid
printf 'PidFile "%s"\n' "$custom_pid_file" >> "$data/sshd_config"
hup_count_file=$tmp/hup-count
printf '0\n' > "$hup_count_file"
cat > "$bin/mock-hup-sshd" <<'EOF'
#!/usr/bin/env python3
import os, re, signal, sys, time

mode, pid_file, data_dir, proc_dir, sshd_bin, hup_file = sys.argv[1:7]
pid = os.getpid()
ino = [60000]

def update_sock():
    ino[0] += 1
    port = 22
    with open(os.path.join(data_dir, "sshd_config"), "r") as f:
        for line in f:
            m = re.match(r"^\s*Port\s+(\d+)", line, re.I)
            if m:
                port = int(m.group(1))
                break
    os.makedirs(f"{proc_dir}/{pid}/fd", exist_ok=True)
    os.makedirs(f"{proc_dir}/{pid}/net", exist_ok=True)
    fd_path = f"{proc_dir}/{pid}/fd/3"
    if os.path.lexists(fd_path):
        os.unlink(fd_path)
    os.symlink(f"socket:[{ino[0]}]", fd_path)
    with open(f"{proc_dir}/{pid}/net/tcp", "w") as f:
        f.write("  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode\n")
        f.write(f"   0: 00000000:{port:04X} 00000000:0000 0A 00000000:00000000 00:00000000 00:00000000     0        0 {ino[0]} 1 0 100 0 0 10 0\n")

def on_hup(_signum, _frame):
    if mode == "fail":
        os._exit(1)
    with open(hup_file, "r") as f:
        n = int(f.read().strip() or "0")
    with open(hup_file, "w") as f:
        f.write(f"{n + 1}\n")
    update_sock()

signal.signal(signal.SIGHUP, on_hup)
signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
signal.signal(signal.SIGINT, lambda *_: sys.exit(0))

os.makedirs(f"{proc_dir}/{pid}", exist_ok=True)
with open(f"{proc_dir}/{pid}/exe", "w") as f:
    f.write(os.path.realpath(sshd_bin) + "\n")
update_sock()
with open(pid_file, "w") as f:
    f.write(f"{pid}\n")

while True:
    time.sleep(1)
EOF
chmod 755 "$bin/mock-hup-sshd"
"$bin/mock-hup-sshd" ok "$custom_pid_file" "$data" "$proc" "$bin/sshd" "$hup_count_file" &
service_pid=$!
attempts=0
while [ ! -s "$proc/$service_pid/net/tcp" ]; do
    [ "$attempts" -lt 100 ] || { echo 'mock-hup-sshd did not initialize' >&2; exit 1; }
    attempts=$((attempts + 1))
    sleep 0.02
done
state=$(SSH_PID_FILE= run state)
printf '%s\n' "$state" | grep -q '^state	running$'
printf '%s\n' "$state" | grep -q '^port	2204$'
! printf '%s\n' "$state" | grep -q '^pending-restart	'
# Changing port while running sends SIGHUP to the same PID and updates active port.
SSH_PID_FILE= run settings set port 2299
kill -0 "$service_pid" 2>/dev/null || { echo 'SIGHUP killed mock sshd' >&2; exit 1; }
[ "$(cat "$hup_count_file")" = 1 ] || { echo 'expected one SIGHUP on settings set' >&2; exit 1; }
state=$(SSH_PID_FILE= run state)
printf '%s\n' "$state" | grep -q '^state	running$'
printf '%s\n' "$state" | grep -q '^port	2299$'
# Saving config while running also reloads in place via SIGHUP.
reloaded_cfg=$(sed 's/^Port 2299$/Port 2298/' "$data/sshd_config")
SSH_PID_FILE= run config save "$(encode "$reloaded_cfg")"
kill -0 "$service_pid" 2>/dev/null
[ "$(cat "$hup_count_file")" = 2 ] || { echo 'expected second SIGHUP on config save' >&2; exit 1; }
state=$(SSH_PID_FILE= run state)
printf '%s\n' "$state" | grep -q '^port	2298$'
SSH_PID_FILE= run settings set port 2299
# Change PidFile in config while old listener is still alive under custom_pid_file.
sed -i "s|$custom_pid_file|$next_pid_file|" "$data/sshd_config"
state=$(SSH_PID_FILE= run state)
printf '%s\n' "$state" | grep -q '^state	running$'
SSH_PID_FILE= run service stop
wait "$service_pid" 2>/dev/null || true
! kill -0 "$service_pid" 2>/dev/null
state=$(SSH_PID_FILE= run state)
printf '%s\n' "$state" | grep -q '^state	stopped$'
rm -rf "$custom_pid_file" "$proc/$service_pid"
service_pid=

# Failed SIGHUP reload (daemon dies on rebind) must roll back sshd_config,
# restart sshd, and not leak the flock descriptor into the restarted daemon.
"$bin/mock-hup-sshd" fail "$next_pid_file" "$data" "$proc" "$bin/sshd" "$hup_count_file" &
service_pid=$!
attempts=0
while [ ! -s "$proc/$service_pid/net/tcp" ]; do
    [ "$attempts" -lt 100 ] || { echo 'mock-fail-hup-sshd did not initialize' >&2; exit 1; }
    attempts=$((attempts + 1))
    sleep 0.02
done
before_rollback=$(cat "$data/sshd_config")
rollback_err=$tmp/rollback.err
if SSH_TEST_START_PIDFILE=$next_pid_file SSH_PID_FILE= run settings set port 2300 2>"$rollback_err"; then
    echo 'expected settings set to fail when daemon exits on SIGHUP' >&2
    exit 1
fi
grep -qi 'restored' "$rollback_err" || {
    echo "rollback error did not mention restore: $(cat "$rollback_err")" >&2
    exit 1
}
[ "$(cat "$data/sshd_config")" = "$before_rollback" ] || {
    echo 'failed reload did not restore previous sshd_config' >&2
    exit 1
}
state=$(SSH_PID_FILE= run state)
printf '%s\n' "$state" | grep -q '^state	running$' || {
    echo 'rollback did not restart sshd' >&2
    exit 1
}
printf '%s\n' "$state" | grep -q '^port	2299$'
SSH_PID_FILE= run service stop
wait "$service_pid" 2>/dev/null || true
service_pid=
# Next config write must acquire the lock immediately (proves fd 9 did not leak).
SSH_PID_FILE= run settings set port 2299

# Missing SSHD_BIN + unreadable /proc/<pid>/exe must never match or kill an unrelated process.
sleep 30 &
unrelated_pid=$!
printf '%s\n' "$unrelated_pid" > "$data/sshd.pid"
mkdir -p "$proc/$unrelated_pid"
rm -f "$proc/$unrelated_pid/exe"
SSH_SSHD_BIN=$tmp/no-such-dir/sshd state=$(SSH_SSHD_BIN=$tmp/no-such-dir/sshd PATH="$bin:$PATH" \
    SSH_DATA_DIR=$data SSH_CORE_DIR=$core SSH_MODULE_DIR=$module \
    SSH_KEYGEN_BIN=$(command -v ssh-keygen) SSH_OPENSSL_BIN=$(command -v openssl) \
    SSH_PRIVATE_DEVPTS=$bin/private-devpts SSH_PID_FILE=$data/sshd.pid \
    SSH_IP_BIN=$bin/ip SSH_SU_BIN=$bin/su SSH_PROC_DIR=$proc \
    SSH_ROOT_UID=$(id -u) SSH_ROOT_GID=$(id -g) \
    SSH_SHELL_UID=$(id -u) SSH_SHELL_GID=$(id -g) \
    sh "$controller" state)
printf '%s\n' "$state" | grep -q '^state	stopped$'
SSH_SSHD_BIN=$tmp/no-such-dir/sshd PATH="$bin:$PATH" \
    SSH_DATA_DIR=$data SSH_CORE_DIR=$core SSH_MODULE_DIR=$module \
    SSH_KEYGEN_BIN=$(command -v ssh-keygen) SSH_OPENSSL_BIN=$(command -v openssl) \
    SSH_PRIVATE_DEVPTS=$bin/private-devpts SSH_PID_FILE=$data/sshd.pid \
    SSH_IP_BIN=$bin/ip SSH_SU_BIN=$bin/su SSH_PROC_DIR=$proc \
    SSH_ROOT_UID=$(id -u) SSH_ROOT_GID=$(id -g) \
    SSH_SHELL_UID=$(id -u) SSH_SHELL_GID=$(id -g) \
    sh "$controller" service stop
kill -0 "$unrelated_pid" 2>/dev/null || {
    echo "service stop killed an unrelated process when SSHD_BIN and exe were missing" >&2
    exit 1
}
kill "$unrelated_pid" 2>/dev/null || true
wait "$unrelated_pid" 2>/dev/null || true
rm -f "$data/sshd.pid"

# Upgraded daemon whose /proc/<pid>/exe ends with " (deleted)" is still recognized and stopped.
sleep 30 &
service_pid=$!
printf '%s\n' "$service_pid" > "$next_pid_file"
mkdir -p "$proc/$service_pid"
printf '%s (deleted)\n' "$(readlink -f "$bin/sshd")" > "$proc/$service_pid/exe"
state=$(SSH_PID_FILE= run state)
printf '%s\n' "$state" | grep -q '^state	running$'
printf '%s\n' "$state" | grep -q '^port	2299$'
SSH_PID_FILE= run service stop
wait "$service_pid" 2>/dev/null || true
! kill -0 "$service_pid" 2>/dev/null
service_pid=

: > "$log"
sleep 30 &
service_pid=$!
printf '%s\n' "$service_pid" > "$next_pid_file"
mkdir -p "$proc/$service_pid"
readlink -f "$bin/sshd" > "$proc/$service_pid/exe"
SSH_TEST_START_PIDFILE=$next_pid_file SSH_PID_FILE= run service restart
wait "$service_pid" 2>/dev/null || true
! kill -0 "$service_pid" 2>/dev/null
grep -q "^su exec '$bin/private-devpts' '$module/opensshd.init' start$" "$log"
SSH_PID_FILE= run service stop
service_pid=

# Dynamic module.prop description tracks running/stopped status, port, auth mode, and autostart.
run settings set autostart 0
grep -qx 'description=status: stopped | autostart off' "$module/module.prop"
run settings set autostart 1
grep -qx 'description=status: stopped' "$module/module.prop"
grep -qx 'id=ksu-ssh' "$module/module.prop"
assert_mode "$module/module.prop" 644

run settings set password-auth 0
SSH_TEST_START_PIDFILE=$next_pid_file SSH_PID_FILE= run service start
grep -qx 'description=status: running | port 2299 | key only' "$module/module.prop"
SSH_PID_FILE= run service stop
grep -qx 'description=status: stopped' "$module/module.prop"

run settings set password-auth 1
SSH_TEST_START_PIDFILE=$next_pid_file SSH_PID_FILE= run service start
SSH_PID_FILE= run sync-description
grep -qx 'description=status: running | port 2299 | key + password' "$module/module.prop"
SSH_PID_FILE= run service stop
grep -qx 'description=status: stopped' "$module/module.prop"

# Symlinked module.prop must never be followed or overwritten.
case $(uname -s) in
	MINGW*|MSYS*) ;;
	*)
		prop_target=$tmp/prop-outside
		printf 'untouched\n' > "$prop_target"
		rm -f "$module/module.prop"
		ln -s "$prop_target" "$module/module.prop"
		run sync-description
		[ "$(cat "$prop_target")" = untouched ]
		;;
esac

printf 'webui controller tests passed\n'
