#!/system/bin/sh
MODDIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)

[ -f /data/ssh/no-autostart ] || \
    /data/adb/ssh/usr/libexec/ssh-core/sshd-private-devpts \
        "$MODDIR/opensshd.init" start
