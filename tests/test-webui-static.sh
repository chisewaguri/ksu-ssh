#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
webroot=$root/module_data/webroot

test -f "$webroot/index.html"
test -f "$webroot/style.css"
test -f "$webroot/app.js"
test -f "$webroot/vendor/kernelsu.js"
test -f "$root/module_data/common/ksu-ssh-webui"

grep -Fq './vendor/kernelsu.js' "$webroot/app.js"
grep -Fq '/data/adb/ssh/bin/ksu-ssh-webui' "$webroot/app.js"
grep -Fq 'chmod 755 /data/adb/ssh/bin/ksu-ssh-webui' "$root/module_data/customize.sh"
grep -Fq 'aria-label=' "$webroot/index.html"
grep -Fq 'Password sign-in' "$webroot/index.html"
grep -Fq 'Key or password' "$webroot/index.html"
grep -Fq '$("#root-password").disabled = !passwords' "$webroot/app.js"
grep -Fq 'prefers-color-scheme: dark' "$webroot/style.css"
grep -Fq 'prefers-reduced-motion: reduce' "$webroot/style.css"
grep -Fq 'prefers-reduced-transparency: reduce' "$webroot/style.css"
grep -Fq 'mui.kernelsu.org/internal/colors.css' "$webroot/style.css"

# The manager serves mui.kernelsu.org/internal itself, so it is not a remote fetch.
if find "$webroot" -type f \( -name '*.html' -o -name '*.css' -o -name '*.js' \) \
    -exec sed 's#https://mui\.kernelsu\.org/internal/[a-z]*\.css##g' {} + |
    grep -Eq 'https?://|src="//'; then
    echo "webui contains a remote asset" >&2
    exit 1
fi

if grep -Eq '\bspawn\s*\(' "$webroot/app.js"; then
    echo "webui uses spawn, which merges output records" >&2
    exit 1
fi
if grep -Eq 'replaceChildren|Object\.fromEntries|\.finally\(|globalThis' "$webroot/app.js" "$webroot/vendor/kernelsu.js"; then
    echo "webui uses JS APIs unavailable in older Android WebViews" >&2
    exit 1
fi
if grep -Eq '(^|[[:space:]|&;])awk([[:space:]]|$)' "$root/module_data/common/ksu-ssh-webui"; then
    echo "controller depends on awk, which is missing on Android 7/8" >&2
    exit 1
fi
grep -Fq '[CONTROLLER, ...args].map(shellQuote)' "$webroot/app.js"

printf 'webui static tests passed\n'
