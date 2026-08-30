#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=${TMPDIR:-/tmp}/ksu-ssh-uninstall-$$
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
mkdir -p "$tmp/bin" "$tmp/ssh-bin"

# Keep the real install link helper and unlink logic, pointed at the fixture.
sed -n '/^link_if_unowned() {/,/^link_if_unowned .*passwd"/p' "$root/module_data/customize.sh" |
    sed -e "s|/data/adb/ssh/bin/\$f|$tmp/ssh-bin/\$f|g" \
        -e "s|\\\$BINDIR|$tmp/bin|g" > "$tmp/install-links"
sed -e '1,2c\:' \
    -e "s|BINDIR=/data/adb/ksu/bin|BINDIR=$tmp/bin|" \
    "$root/module_data/uninstall.sh" > "$tmp/uninstall"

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
fi

KSU=true APATCH=false sh "$tmp/uninstall"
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

printf 'uninstall link tests passed\n'
