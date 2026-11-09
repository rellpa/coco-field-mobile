#!/bin/bash
# Helper adb untuk smoke emulator. source file ini.
export PATH=$HOME/Library/Android/sdk/platform-tools:$PATH
PKG=com.example.cocoa_field_mobile
SHOTS=${TMPDIR:-/tmp}/cocoa_smoke; mkdir -p "$SHOTS"
dumpx() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml 2>/dev/null; }
# bounds center node pertama yg attr (text|content-desc) PERSIS = $1 (atau regex $2=re)
center() {
  dumpx | python3 -c '
import re,sys,html
want,mode=sys.argv[1],sys.argv[2]
for n in re.findall(r"<node [^>]*>",sys.stdin.read()):
    vals=[html.unescape(v) for v in re.findall(r"(?:text|content-desc|resource-id)=\"([^\"]*)\"",n)]
    hit=any((v==want) if mode=="eq" else re.search(want,v) for v in vals)
    if hit:
        x1,y1,x2,y2=map(int,re.search(r"bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"",n).groups())
        print((x1+x2)//2,(y1+y2)//2);break' "$1" "${2:-eq}"
}
tap() { local c; c=$(center "$1" "$2"); if [ -z "$c" ]; then echo "NF: $1"; return 1; fi; adb shell input tap $c; sleep "${3:-2}"; }
waitfor() { for _ in $(seq 1 ${3:-10}); do [ -n "$(center "$1" "${2:-eq}")" ] && return 0; sleep 2; done; echo "TIMEOUT: $1"; return 1; }
descs() { dumpx | grep -o '\(content-desc\|text\)="[^"]*"' | grep -E "$1" | sort -u; }
down() { adb shell input swipe 360 900 360 200 600; sleep 1.5; }
shot() { adb exec-out screencap -p > "$SHOTS/$1.png"; echo "$SHOTS/$1.png"; }
# tap EditText ke-N (0-based) yang terlihat, ganti isinya dengan $2
edit_nth() {
  local c; c=$(dumpx | python3 -c '
import re,sys
ns=[n for n in re.findall(r"<node [^>]*>",sys.stdin.read()) if "android.widget.EditText" in n]
n=ns[int(sys.argv[1])]
x1,y1,x2,y2=map(int,re.search(r"bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"",n).groups())
print((x1+x2)//2,(y1+y2)//2)' "$1" 2>/dev/null)
  [ -z "$c" ] && { echo "NF edit $1"; return 1; }
  adb shell input tap $c; sleep 1
  adb shell input keyevent 123; for _ in $(seq 1 40); do adb shell input keyevent 67; done  # MOVE_END + DEL
  adb shell input text "$2"; sleep 1
}
hidekb() { adb shell dumpsys input_method | grep -q "mInputShown=true" && adb shell input keyevent 4; sleep 1; }
edits() { dumpx | grep -o '<node[^>]*EditText[^>]*>' | grep -o 'text="[^"]*"'; }
