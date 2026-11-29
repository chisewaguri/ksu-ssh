#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=${TMPDIR:-/tmp}/ksu-ssh-uninstall-$$
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
mkdir -p "$tmp/bin" "$tmp/ssh-bin"

# Keep the real install link helper and unlink logic, pointed at the fixture.
{
    printf 'MODPATH=%s/mod-ksu\n' "$tmp"
    printf 'BINDIR=%s/bin\n' "$tmp"
    sed -n '/^link_if_unowned() {/,/^fi$/p' "$root/module_data/customize.sh" |
        sed -e "s|/data/adb/ssh/bin/\$f|$tmp/ssh-bin/\$f|g"
} > "$tmp/install-links"
mkdir -p "$tmp/mod-ksu"
: > "$tmp/mod-ksu/action.sh"
sed -e "s|/data/adb/ssh/bin/ksu-ssh-webui|$tmp/stop-controller|g" \
    -e '4,5c\:' \
    -e "s|BINDIR=/data/adb/ksu/bin|BINDIR=$tmp/bin|" \
    "$root/module_data/uninstall.sh" > "$tmp/uninstall"
cat > "$tmp/stop-controller" <<EOF
#!/bin/sh
printf '%s\n' "\$*" > "$tmp/stopped"
exit \${TEST_STOP_RC:-0}
EOF
chmod 755 "$tmp/stop-controller"

case $(uname -s) in
    MINGW*|MSYS*) symlinks=false ;;
    *) symlinks=true ;;
esac
if [ "$symlinks" = true ]; then
    ln -s /another/module/openssl "$tmp/bin/openssl"
fi
printf 'owned elsewhere\n' > "$tmp/bin/scp"

if [ "$symlinks" = true ]; then
    sh "$tmp/install-links"
    [ "$(readlink "$tmp/ssh-bin/openssl")" = /data/adb/ssh/usr/libexec/ssh-core/wrapper ]
    [ "$(readlink "$tmp/ssh-bin/scp")" = /data/adb/ssh/usr/libexec/ssh-core/wrapper ]
    [ "$(readlink "$tmp/bin/ssh")" = /data/adb/ssh/usr/libexec/ssh-core/wrapper ]
    [ "$(readlink "$tmp/bin/passwd")" = /data/adb/ssh/bin/passwd ]
    [ "$(readlink "$tmp/bin/openssl")" = /another/module/openssl ] || {
        echo 'install overwrote a foreign symlink' >&2
        exit 1
    }
    [ -f "$tmp/bin/scp" ] && [ ! -L "$tmp/bin/scp" ] || {
        echo 'install overwrote a non-owned binary' >&2
        exit 1
    }
    [ ! -e "$tmp/mod-ksu/action.sh" ] || {
        echo 'KernelSU install did not remove action.sh' >&2
        exit 1
    }
    [ -f "$tmp/mod-ksu/skip_mount" ] || {
        echo 'KernelSU install did not create skip_mount' >&2
        exit 1
    }

    # Verify Magisk branch keeps action.sh, skips skip_mount, and links system/bin.
    mkdir -p "$tmp/mod-magisk"
    : > "$tmp/mod-magisk/action.sh"
    {
        printf 'MODPATH=%s/mod-magisk\n' "$tmp"
        printf 'BINDIR=\n'
        sed -n '/^link_if_unowned() {/,/^fi$/p' "$root/module_data/customize.sh" |
            sed -e "s|/data/adb/ssh/bin/\$f|$tmp/ssh-bin/\$f|g"
    } > "$tmp/install-magisk"
    sh "$tmp/install-magisk"
    [ -f "$tmp/mod-magisk/action.sh" ] && [ -x "$tmp/mod-magisk/action.sh" ] || {
        echo 'Magisk install did not keep executable action.sh' >&2
        exit 1
    }
    [ ! -e "$tmp/mod-magisk/skip_mount" ] || {
        echo 'Magisk install unexpectedly created skip_mount' >&2
        exit 1
    }
    [ "$(readlink "$tmp/mod-magisk/system/bin/ssh")" = /data/adb/ssh/usr/libexec/ssh-core/wrapper ]
    [ "$(readlink "$tmp/mod-magisk/system/bin/passwd")" = /data/adb/ssh/bin/passwd ]
fi

# Failed stop must abort uninstall before removing commands.
if TEST_STOP_RC=1 KSU=true APATCH=false sh "$tmp/uninstall"; then
    echo 'uninstall succeeded after stop failed' >&2
    exit 1
fi
if [ "$symlinks" = true ]; then
    [ "$(readlink "$tmp/bin/ssh")" = /data/adb/ssh/usr/libexec/ssh-core/wrapper ] || {
        echo 'uninstall removed links after stop failed' >&2
        exit 1
    }
fi

KSU=true APATCH=false sh "$tmp/uninstall"
[ "$(cat "$tmp/stopped" 2>/dev/null || true)" = 'service stop' ] || {
    echo 'uninstall did not stop sshd before removing files' >&2
    exit 1
}
[ -f "$tmp/bin/scp" ] || {
    echo 'uninstall removed a command it did not own' >&2
    exit 1
}
if [ "$symlinks" = true ]; then
    [ ! -e "$tmp/bin/ssh" ] && [ ! -L "$tmp/bin/ssh" ]
    [ ! -e "$tmp/bin/passwd" ] && [ ! -L "$tmp/bin/passwd" ]
    [ "$(readlink "$tmp/bin/openssl")" = /another/module/openssl ]
fi

# Verify x64 maps to x86_64 in customize.sh for KernelSU and APatch installs.
x64_arch=$(ARCH=x64 sh -c "$(sed -n '/^case "\$ARCH" in/,/^esac$/p' "$root/module_data/customize.sh"); printf '%s' \"\$BIN_ARCH\"")
[ "$x64_arch" = x86_64 ] || {
    echo "customize.sh mapped ARCH=x64 to '$x64_arch' instead of x86_64" >&2
    exit 1
}

# Verify module.mk rewrites any host startup shell (including /sbin/sh) to /system/bin/sh.
init_sed_line=$(sed -n '/1s:\^#!.*:#!\/system\/bin\/sh:/p' "$root/module.mk")
[ -n "$init_sed_line" ] || {
    echo 'module.mk does not rewrite arbitrary shebangs in opensshd.init' >&2
    exit 1
}
for shebang in '#!/sbin/sh' '#!/bin/sh' '#!/usr/bin/sh'; do
    rewritten=$(printf '%s\nSSHD=$prefix/sbin/sshd\n' "$shebang" |
        sed -e '1s:^#!.*:#!/system/bin/sh:' -e 's#sbin#bin#' | head -n 1)
    [ "$rewritten" = '#!/system/bin/sh' ] || {
        echo "shebang '$shebang' became '$rewritten'" >&2
        exit 1
    }
done

# Verify customize.sh prepare_dir/prepare_file do not follow symlinks left in an old shell tree.
if [ "$symlinks" = true ]; then
    victim=$tmp/victim
    printf 'keep\n' > "$victim"
    chmod 600 "$victim"
    mkdir -p "$tmp/ssh-tree/shell/.ssh"
    ln -s "$victim" "$tmp/ssh-tree/shell/.ssh/authorized_keys"
    prep_script=$tmp/prep-tree
    sed -n '/^prepare_dir() {/,/^}$/p; /^prepare_file() {/,/^}$/p' "$root/module_data/customize.sh" |
        sed 's/chown /true /g' > "$prep_script"
    cat >> "$prep_script" <<EOF
prepare_dir "$tmp/ssh-tree/shell" 0:2000 750
prepare_dir "$tmp/ssh-tree/shell/.ssh" 0:2000 750
prepare_file "$tmp/ssh-tree/shell/.ssh/authorized_keys" 0:2000 640
EOF
    sh "$prep_script"
    [ ! -L "$tmp/ssh-tree/shell/.ssh/authorized_keys" ] && [ -f "$tmp/ssh-tree/shell/.ssh/authorized_keys" ]
    [ "$(stat -c %a "$victim")" = 600 ] || {
        echo 'customize.sh followed symlink and changed victim permissions' >&2
        exit 1
    }
    [ "$(cat "$victim")" = keep ]
fi

# Verify customize.sh's upgrade stop gate uses the bundled controller and aborts on failure.
mkdir -p "$tmp/up-tmp/common"
printf '#!/bin/sh\n# old-binary\nexit 0\n' > "$tmp/fake-sshd"
cat > "$tmp/up-tmp/common/ksu-ssh-webui" <<EOF
#!/bin/sh
printf '%s\n' "\$*" > "$tmp/upgrade-stopped"
exit \${TEST_UPGRADE_STOP_RC:-0}
EOF
chmod 755 "$tmp/fake-sshd" "$tmp/up-tmp/common/ksu-ssh-webui"
upgrade_gate=$tmp/upgrade-gate
{
    printf 'abort() { echo "abort: $*" >&2; exit 1; }\n'
    printf 'TMPDIR=%s\n' "$tmp/up-tmp"
    sed -n '/^if \[ -x \/data\/adb\/ssh\/usr\/libexec\/ssh-core\/sshd \]; then/,/^fi$/p' "$root/module_data/customize.sh" |
        sed "s|/data/adb/ssh/usr/libexec/ssh-core/sshd|$tmp/fake-sshd|g"
    printf 'printf "new-binary\\n" > "%s"\n' "$tmp/fake-sshd"
} > "$upgrade_gate"
if TEST_UPGRADE_STOP_RC=1 sh "$upgrade_gate" >/dev/null 2>&1; then
    echo 'upgrade stop gate did not abort when bundled stop failed' >&2
    exit 1
fi
grep -Fq 'old-binary' "$tmp/fake-sshd" || {
    echo 'upgrade overwrote installed sshd binary after stop failed' >&2
    exit 1
}
TEST_UPGRADE_STOP_RC=0 sh "$upgrade_gate"
grep -Fq 'new-binary' "$tmp/fake-sshd" || {
    echo 'upgrade did not proceed after stop succeeded' >&2
    exit 1
}
[ "$(cat "$tmp/upgrade-stopped")" = 'service stop' ] || {
    echo 'upgrade stop gate did not invoke bundled controller service stop' >&2
    exit 1
}

printf 'uninstall link tests passed\n'
