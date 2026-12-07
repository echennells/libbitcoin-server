#!/bin/bash
# probe2.sh mac|winbx
set -u
SRV=https://github.com/libbitcoin/libbitcoin-server/releases/download/v4.0.4296
EXP=https://github.com/libbitcoin/libbitcoin-explorer/releases/download/v4.0.2934
get() { curl -sSfL --retry 5 --retry-all-errors -o "$1" "$2/$1"; }
mkdir -p rel && cd rel

if [ $1 = winbx ]; then
  B=bx-windows-$2.exe; get $B $EXP
  pass=0
  while IFS='|' read c in want; do
    want=$(printf %s "$want" | tr -d '\r')
    got=$(./$B $c $in < /dev/null 2>&1 | tr -d '\r' | head -1)
    if [ "$got" = "$want" ]; then pass=$((pass+1)); echo "ok   $c"; else echo "FAIL $c got=[$got] want=[$want]"; fi
  done < ../bx-expected.txt
  echo "bx $B $pass/6 pass"
  exit 0
fi

echo "cpu: $(sysctl -n machdep.cpu.brand_string) | macOS $(sw_vers -productVersion) | csrutil: $(csrutil status 2>&1 | head -1)"
echo "cpu avx512: $(sysctl -n hw.optional.avx512f 2>/dev/null) | leaf7: $(sysctl -n machdep.cpu.leaf7_features 2>/dev/null)"
for t in avx512 avx512-shani avx512ifma avx512-avxifma avxifma avx2; do
  b=bs-macos-x64-$t; get $b $SRV; chmod +x $b
  ./$b --version > v.out 2>&1 < /dev/null; rc=$?
  ./$b --hardware > h.out 2>&1 < /dev/null; hrc=$?
  echo "$b: --version rc=$rc out=[$(head -c 100 v.out | tr '\n' ' ')] | --hardware rc=$hrc out=[$(head -c 60 h.out | tr '\n' ' ')]"
done

B=bs-macos-x64-avx512
get $B.dSYM.zip $SRV && unzip -q $B.dSYM.zip && ls -d *.dSYM
echo "== lldb"
lldb --batch -o "target create ./$B" -o "target symbols add ./$B.dSYM" -o "process launch -- --version" \
  -k "thread backtrace -c 25" -k "disassemble --pc --count 4" -k "register read rip" 2>&1 | grep -vE '^\s*$' | head -70
echo "== crash report"
sleep 5
R=$(ls -t ~/Library/Logs/DiagnosticReports/bs-macos-x64-avx512* 2>/dev/null | head -1)
if [ -n "$R" ]; then
  echo "report: $R"
  grep -E '"(type|signal|subtype|codes)"' "$R" | head -6
  python3 - "$R" <<'PYEOF'
import json, sys
t = open(sys.argv[1]).read()
hdr, body = t.split("\n", 1)
d = json.loads(body)
imgs = d.get("usedImages", [])
for th in d.get("threads", []):
    if th.get("triggered"):
        for f in th.get("frames", [])[:15]:
            img = imgs[f["imageIndex"]] if f.get("imageIndex") is not None and f["imageIndex"] < len(imgs) else {}
            print("frame", img.get("name", "?"), hex(f.get("imageOffset", 0)), f.get("symbol", ""), f.get("symbolLocation", ""))
print("exception:", d.get("exception"))
PYEOF
else
  echo "no crash report found"; ls -t ~/Library/Logs/DiagnosticReports | head -5
fi
