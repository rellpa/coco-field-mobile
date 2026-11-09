#!/bin/bash
# Lanjutan smoke: dari editor (sudah 4 titik) -> Selesai -> Simpan -> reopen.
export PATH=$HOME/Library/Android/sdk/platform-tools:$PATH
PKG=com.example.cocoa_field_mobile
dumpx() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml; }
tapdesc() {
  local B x1 y1 x2 y2
  B=$(dumpx | grep -o "<node[^>]*content-desc=\"$1\"[^>]*>" | grep -o 'bounds="[^"]*"' | head -1)
  read -r x1 y1 x2 y2 <<< "$(echo "$B" | sed -E 's/bounds="\[([0-9]+),([0-9]+)\]\[([0-9]+),([0-9]+)\]"/\1 \2 \3 \4/')"
  if [ -z "$x1" ]; then echo "NF $1"; return 1; fi
  adb shell input tap $(( (x1+x2)/2 )) $(( (y1+y2)/2 )); sleep 2
}
descs() { dumpx | grep -o 'content-desc="[^"]*"' | grep -E "$1" | sort -u; }
down() { adb shell input swipe 360 900 360 200 600; sleep 1; adb shell input swipe 360 900 360 200 600; sleep 2; }
tapdesc Selesai || exit 1
descs "Titik dari peta"
tapdesc "Simpan draft" || exit 1
sleep 2; down
descs "tersimpan|Luas"
adb exec-out screencap -p > "$TMPDIR/cocoa_smoke/s8.png"
adb shell am force-stop $PKG
adb shell am start -n $PKG/.MainActivity >/dev/null; sleep 8
echo "--- after reopen"
descs "Draft|draft" | head
