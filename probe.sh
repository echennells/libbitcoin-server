#!/bin/bash
# probe.sh <platform> <arch>: runtime check of published release binaries on a hosted runner.
# platform: linux|macos|windows   arch: x64|arm64
set -u
PLAT=$1; ARCH=$2
SRV=https://github.com/libbitcoin/libbitcoin-server/releases/download/v4.0.4296
EXP=https://github.com/libbitcoin/libbitcoin-explorer/releases/download/v4.0.2934
EXT=""; [ $PLAT = windows ] && EXT=.exe
if [ $ARCH = x64 ]; then TIERS="'' sse41 shani avx2 avx2-shani avxifma avx512 avx512-shani avx512ifma avx512-avxifma"; else TIERS="'' sha2 sha3"; fi
name() { [ "$1" = "''" ] && echo bs-$PLAT-$ARCH$EXT || echo bs-$PLAT-$ARCH-$1$EXT; }
sha() { if command -v sha256sum > /dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }
OUT=$PWD/summary.txt; : > $OUT
say() { echo "$*" | tee -a $OUT; }

mkdir -p rel && cd rel
for t in $TIERS; do curl -sSfL --retry 5 --retry-all-errors -o $(name $t) $SRV/$(name $t) || say "DOWNLOAD FAILED $(name $t)"; done
curl -sSfL --retry 5 --retry-all-errors -o selector-$PLAT-$ARCH$EXT $SRV/selector-$PLAT-$ARCH$EXT || say "DOWNLOAD FAILED selector"
curl -sSfL --retry 5 --retry-all-errors -o bx-$PLAT-$ARCH$EXT $EXP/bx-$PLAT-$ARCH$EXT || say "DOWNLOAD FAILED bx"
chmod +x * 2>/dev/null
sha * > ../sha256.txt

say "== runner: $(uname -sm) | $RUNNER_OS $RUNNER_ARCH | $ImageOS $ImageVersion"
case $PLAT in
  linux)   say "cpu: $(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2)";;
  macos)   say "cpu: $(sysctl -n machdep.cpu.brand_string) | macOS $(sw_vers -productVersion)";;
  windows) say "cpu: $(powershell -NoProfile -Command '(Get-CimInstance Win32_Processor).Name' | tr -d '\r') | $(cmd //c ver | tr -d '\r' | grep -v '^$')";;
esac
say "== hardware report from $(name "''")"
./$(name "''") --hardware < /dev/null 2>&1 | tr -d '\r' | grep -E 'platform:|^platform|^build' | tee -a $OUT
REC=$(./$(name "''") --hardware < /dev/null 2>&1 | tr -d '\r' | grep -E '^platform' | awk '{print $2}')

say "== tiers: --version"
for t in $TIERS; do
  b=$(name $t)
  v=$(./$b --version < /dev/null 2>&1 | tr -d '\r'); rc=$?
  line=$(echo "$v" | grep -m1 -E 'libbitcoin-server|lacks' | tr -s ' .' ' ')
  say "$b rc=$rc | ${line:-$(echo "$v" | head -c 120)}"
done

say "== selector"
s=$(./selector-$PLAT-$ARCH$EXT v4.0.4296 < /dev/null 2>&1 | tr -d '\r'); say "selector rc=$? -> $s"
say "selector --tags: $(./selector-$PLAT-$ARCH$EXT --tags < /dev/null 2>&1 | tr -d '\r' | tr '\n' ' ')"

say "== signing"
case $PLAT in
  macos)
    for b in $(name "''") bx-$PLAT-$ARCH; do
      say "$b codesign: $(codesign -dv --verbose=2 $b 2>&1 | grep -E '^(Signature|Authority|TeamIdentifier|CodeDirectory)' | tr '\n' ' ')"
      say "$b spctl: $(spctl -a -t exec -vv $b 2>&1 | tr '\n' ' ')"
    done;;
  windows)
    for b in $(name "''") bx-$PLAT-$ARCH$EXT; do
      say "$b authenticode: $(powershell -NoProfile -Command "(Get-AuthenticodeSignature .\\$b).Status" | tr -d '\r')"
    done;;
esac

say "== bx known answers"
pass=0; fail=""
while IFS='|' read c in want; do
  got=$(./bx-$PLAT-$ARCH$EXT $c $in < /dev/null 2>&1 | tr -d '\r' | head -1)
  [ "$got" = "$want" ] && pass=$((pass+1)) || fail="$fail $c(got:${got:0:50})"
done < ../bx-expected.txt
say "bx $pass/$(wc -l < ../bx-expected.txt) pass$fail"

say "== node: ${REC:-none} for 60 s (fresh mainnet store, shrunk tables, 8 outbound)"
if [ -n "$REC" ] && [ -x "./$REC$EXT" -o -x "./$REC" ]; then
  B=./$REC; [ -x "$B" ] || B=./$REC$EXT
  mkdir -p ../node && cd ../node
  $OLDPWD/$B -c ../c.cfg -a -m > make.log 2>&1; say "make rc=$?"
  $OLDPWD/$B -c ../c.cfg -a > run.log 2>&1 < /dev/null &
  pid=$!
  sleep 60
  if [ $PLAT = windows ]; then
    kill $pid 2>/dev/null; sleep 5; say "stop: hard kill (no console Ctrl-C from bash on Windows)"
  else
    kill -INT $pid; for i in $(seq 1 60); do kill -0 $pid 2>/dev/null || break; sleep 1; done
    wait $pid; say "stop: SIGINT, exit rc=$? after ${i}s, clean=$(grep -c 'Node stopped successfully' run.log)"
  fi
  E=mainnet/events.log
  say "headers=$(grep -c '^header_organized' $E 2>/dev/null) channels=$(grep -c '^channel_opened' $E 2>/dev/null) seeds_ok=$(grep -c 'seeding complete' run.log) crash=$(grep -a -cE 'Illegal|Segmentation|Floating|Aborted|terminate called|exception' run.log)"
  tail -5 run.log | tr -d '\r' | cut -c1-160
fi
