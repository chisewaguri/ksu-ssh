#!/system/bin/sh
TMPDIR="$MODPATH/tmp"

case "$ARCH" in
    x64) BIN_ARCH=x86_64 ;;
    *) BIN_ARCH=$ARCH ;;
esac

mkdir -p "$TMPDIR" /data/adb/ssh/bin /data/adb/ssh/usr/lib /data/adb/ssh/usr/libexec/ssh-core

unzip -o "$ZIPFILE" 'common/opensshd.init' -d "$MODPATH/tmp" >&2
unzip -o "$ZIPFILE" 'common/wrapper' -d "$MODPATH/tmp" >&2
unzip -o "$ZIPFILE" 'common/passwd' -d "$MODPATH/tmp" >&2
unzip -o "$ZIPFILE" 'common/ksu-ssh-webui' -d "$MODPATH/tmp" >&2
unzip -o "$ZIPFILE" "arch/$BIN_ARCH/*" -d "$TMPDIR" >&2

# Stop any running daemon with the bundled controller before overwriting binaries,
# so upgrades from older releases cannot bypass custom PidFile or /proc verification.
if [ -x /data/adb/ssh/usr/libexec/ssh-core/sshd ]; then
    sh "$TMPDIR/common/ksu-ssh-webui" service stop >/dev/null 2>&1 ||
        abort "failed to stop running sshd"
fi

mv "$TMPDIR/common/opensshd.init" "$MODPATH"
mv "$TMPDIR/common/wrapper" /data/adb/ssh/usr/libexec/ssh-core
mv "$TMPDIR/common/passwd" /data/adb/ssh/bin/
mv "$TMPDIR/common/ksu-ssh-webui" /data/adb/ssh/bin/
mv "$TMPDIR/arch/$BIN_ARCH/lib"/* /data/adb/ssh/usr/lib/ || abort "cannot install SSH libraries"
mv "$TMPDIR/arch/$BIN_ARCH/bin"/* /data/adb/ssh/usr/libexec/ssh-core/ || abort "cannot install SSH binaries"

if [ "$KSU" = true ]; then
    BINDIR=/data/adb/ksu/bin
elif [ "$APATCH" = true ]; then
    BINDIR=/data/adb/ap/bin
elif [ -n "$MAGISK_VER_CODE" ]; then
    BINDIR=
else
    abort "This module requires KernelSU, APatch, or Magisk"
fi

link_if_unowned() {
    target=$1
    link=$2
    if [ ! -e "$link" ] && [ ! -L "$link" ]; then
        ln -s "$target" "$link"
    elif [ -L "$link" ] && [ "$(readlink "$link")" = "$target" ]; then
        ln -sf "$target" "$link"
    fi
}

if [ -n "$BINDIR" ]; then
    for f in scp sftp sftp-server ssh ssh-keygen sshd sshd-session sshd-auth rsync openssl; do
        ln -sf /data/adb/ssh/usr/libexec/ssh-core/wrapper "/data/adb/ssh/bin/$f"
        link_if_unowned /data/adb/ssh/usr/libexec/ssh-core/wrapper "$BINDIR/$f"
    done
    link_if_unowned /data/adb/ssh/bin/passwd "$BINDIR/passwd"
    rm -f "$MODPATH/action.sh"
    touch "$MODPATH/skip_mount"
else
    # Magisk does not add a manager bin directory to PATH and has no built-in
    # WebUI viewer, so expose commands via /system/bin and keep action.sh.
    mkdir -p "$MODPATH/system/bin"
    for f in scp sftp sftp-server ssh ssh-keygen sshd sshd-session sshd-auth rsync openssl; do
        ln -sf /data/adb/ssh/usr/libexec/ssh-core/wrapper "/data/adb/ssh/bin/$f"
        ln -sf /data/adb/ssh/usr/libexec/ssh-core/wrapper "$MODPATH/system/bin/$f"
    done
    ln -sf /data/adb/ssh/bin/passwd "$MODPATH/system/bin/passwd"
    chmod 755 "$MODPATH/action.sh"
fi

sed -i "s#^prefix=.*#prefix=/data/adb/ssh#" "$MODPATH/opensshd.init"

# Take root ownership of each path component before touching or chmodding files
# inside it so symlinks left by an older shell-owned install are never followed.
prepare_dir() {
    p=$1
    owner=$2
    mode=$3
    if [ -L "$p" ] || { [ -e "$p" ] && [ ! -d "$p" ]; }; then
        rm -f "$p"
    fi
    [ -d "$p" ] || mkdir "$p"
    chown "$owner" "$p"
    chmod "$mode" "$p"
}

prepare_file() {
    p=$1
    owner=$2
    mode=$3
    if [ -L "$p" ] || { [ -e "$p" ] && [ ! -f "$p" ]; }; then
        rm -f "$p"
    fi
    [ -f "$p" ] || : > "$p"
    chown "$owner" "$p"
    chmod "$mode" "$p"
}

mkdir -p /data/ssh
prepare_dir /data/ssh/etc 0:0 700
prepare_dir /data/ssh/root 0:0 700
prepare_dir /data/ssh/root/.ssh 0:0 700
prepare_dir /data/ssh/shell 0:2000 750
prepare_dir /data/ssh/shell/.ssh 0:2000 750
prepare_file /data/ssh/etc/shadow 0:0 600
prepare_file /data/ssh/root/.ssh/authorized_keys 0:0 600
prepare_file /data/ssh/shell/.ssh/authorized_keys 0:2000 640

if [ ! -f /data/ssh/sshd_config ]; then
    unzip -o "$ZIPFILE" 'common/sshd_config' -d "$TMPDIR" >&2
    mv "$TMPDIR/common/sshd_config" /data/ssh/
fi

rm -rf "$TMPDIR" "$MODPATH/arch"

chmod -R 755 /data/adb/ssh/usr/libexec/ssh-core
chmod 755 /data/adb/ssh/bin/passwd
chmod 755 /data/adb/ssh/bin/ksu-ssh-webui
chmod -R 644 /data/adb/ssh/usr/lib/*
chmod 755 "$MODPATH/opensshd.init" "$MODPATH/service.sh"
chmod 600 /data/ssh/sshd_config
chown -R 0:0 /data/adb/ssh
chown 0:0 /data/ssh/sshd_config

/data/adb/ssh/bin/ssh-keygen -A >/dev/null 2>&1 || true

export MODULE_HOT_INSTALL_REQUEST=true
export MODULE_HOT_RUN_SCRIPT=service.sh
