#!/bin/bash
# Emulator smoke: buka editor peta, ambil 4 titik GPS (geo fix palsu), Selesai, simpan.
export PATH=$HOME/Library/Android/sdk/platform-tools:$PATH
PKG=com.example.cocoa_field_mobile
OUT=${TMPDIR:-/tmp}/cocoa_smoke; mkdir -p "$OUT"
dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > "$OUT/ui.xml"; }
# tap first node whose text/content-desc contains $1
tapx() {
  dump
  local b; b=$(python3 - "$1" "$OUT/ui.xml" <<'EOF'
import re,sys
want,path=sys.argv[1],sys.argv[2]
for m in re.finditer(r'<node [^>]*>', open(path).read()):
    n=m.group(0)
    t=(re.search(r'text="([^"]*)"',n).group(1)+' '+re.search(r'content-desc="([^"]*)"',n).group(1))
    if want in t:
        x1,y1,x2,y2=map(int,re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',n).groups())
        print((x1+x2)//2,(y1+y2)//2);break
EOF
)
  [ -z "$b" ] && { echo "NOT FOUND: $1"; return 1; }
  adb shell input tap $b; sleep 1.5
}
has() {
  for _ in 1 2 3 4 5 6; do dump; grep -q "$1" "$OUT/ui.xml" && { echo "OK: $1"; return 0; }; sleep 2; done
  echo "MISSING: $1"; return 1
}

adb shell am force-stop $PKG
adb shell am start -n $PKG/.MainActivity >/dev/null; sleep 6
has 'Simpan draft' || exit 1
tapx 'Draft baru' || true
# scroll down to map button
adb shell input swipe 360 900 360 200 600; sleep 1; adb shell input swipe 360 900 360 200 600; sleep 2
tapx 'Gambar di peta' || exit 1
sleep 4
has 'Titik GPS' || exit 1
# 4 sudut ~110x110 m di Berau
for c in "117.5000 2.1500" "117.5010 2.1500" "117.5010 2.1510" "117.5000 2.1510"; do
  adb emu geo fix $c >/dev/null; sleep 2
  tapx 'Titik GPS' || exit 1
  sleep 4
done
dump; grep -o 'Titik GPS ditambah[^"]*\|[0-9] titik · [^"]*\|Izin lokasi[^"]*\|GPS mati[^"]*\|Lokasi belum[^"]*' "$OUT/ui.xml" | sort -u
adb exec-out screencap -p > "$OUT/map.png"
tapx 'Selesai' || exit 1
has 'Titik dari peta dimasukkan' || exit 1
adb shell input swipe 360 900 360 200 600; sleep 1; adb shell input swipe 360 900 360 200 600; sleep 2
tapx 'Simpan draft' || exit 1
adb shell input swipe 360 900 360 200 600; sleep 1; adb shell input swipe 360 900 360 200 600; sleep 2
dump; grep -o 'Draft tersimpan[^"]*\|Luas polygon tersimpan[^"]*' "$OUT/ui.xml" | sort -u
adb exec-out screencap -p > "$OUT/form.png"
echo "screens: $OUT"
