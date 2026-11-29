#!/system/bin/sh
ID=ksu-ssh
REPO=KOWX712/KsuWebUIStandalone
APK_PATH=/data/adb/ssh/ksuwebui.apk
ORG_PATH=$PATH

manual_download() {
    echo "$1"
    sleep 3
    PATH=$ORG_PATH
    am start -a android.intent.action.VIEW -d "https://github.com/$REPO/releases"
    exit 1
}

download() {
    PATH="/data/adb/magisk:/data/adb/ksu/bin:/data/adb/ap/bin:/data/data/com.termux/files/usr/bin:$ORG_PATH"
    for attempt in 1 2 3; do
        if command -v curl >/dev/null 2>&1; then
            curl --connect-timeout 10 -Ls "$1" && return 0
        elif command -v busybox >/dev/null 2>&1; then
            busybox wget -T 10 --no-check-certificate -qO- "$1" && return 0
        fi
        echo "! Download failed, retrying ($attempt/3)..." >&2
        sleep 3
    done
    return 1
}

get_webui() {
    echo "- Downloading KsuWebUIStandalone..."
    mkdir -p /data/adb/ssh || manual_download "! Error: Unable to create temporary directory."
    API="https://api.github.com/repos/$REPO/releases/latest"
    URL=$(download "$API" | grep -o '"browser_download_url": "[^"]*"' | cut -d '"' -f 4)
    [ -n "$URL" ] || manual_download "! Error: Unable to get latest release, please download manually."
    download "$URL" > "$APK_PATH" || {
        rm -f "$APK_PATH"
        manual_download "! Error: APK download failed, please download manually."
    }

    echo "- Installing KsuWebUIStandalone..."
    pm install -r "$APK_PATH" || {
        rm -f "$APK_PATH"
        manual_download "! Error: APK installation failed, please download manually."
    }
    rm -f "$APK_PATH"

    echo "- Launching WebUI..."
    PATH=$ORG_PATH
    am start -n "io.github.a13e300.ksuwebui/.WebUIActivity" -e id "$ID"
}

if pm path io.github.a13e300.ksuwebui >/dev/null 2>&1; then
    echo "- Launching WebUI in KsuWebUIStandalone..."
    am start -n "io.github.a13e300.ksuwebui/.WebUIActivity" -e id "$ID"
elif pm path com.dergoogler.mmrl.wx >/dev/null 2>&1; then
    echo "- Launching WebUI in WebUI X..."
    am start -n "com.dergoogler.mmrl.wx/.ui.activity.webui.WebUIActivity" -e MOD_ID "$ID"
else
    echo "! No WebUI app found"
    get_webui
fi
