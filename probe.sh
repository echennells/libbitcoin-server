#!/bin/bash
# probe.sh <platform> <arch>: verify and run the published release binaries on a hosted runner.
set -u
PLAT=$1; ARCH=$2
SRV=v4.0.4587; BX=v4.0.2995; SEL=v4.0.10784
EXT=""; [ $PLAT = windows ] && EXT=.exe
if [ $ARCH = x64 ]; then TIERS="base sse41 shani avx2 avx2-shani avxifma avx512 avx512-shani avx512-avxifma avx512ifma"; else TIERS="base sha2 sha3"; fi
name() { [ "$1" = base ] && echo bs-$PLAT-$ARCH$EXT || echo bs-$PLAT-$ARCH-$1$EXT; }
sha() { if command -v sha256sum > /dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }
ROOT=$PWD; OUT=$ROOT/summary.txt; : > $OUT; mkdir -p out
say() { echo "$*" | tee -a $OUT; }
get() { curl -sSfL --retry 5 --retry-all-errors -o "$1" "https://github.com/libbitcoin/libbitcoin-$2/releases/download/$3/$1" || say "DOWNLOAD FAILED $1"; }

mkdir -p rel && cd rel
for t in $TIERS; do get $(name $t) server $SRV; get $(name $t).asc server $SRV; done
get selector-$PLAT-$ARCH$EXT system $SEL; get selector-$PLAT-$ARCH$EXT.asc system $SEL
get bx-$PLAT-$ARCH$EXT explorer $BX; get bx-$PLAT-$ARCH$EXT.asc explorer $BX
chmod +x * 2>/dev/null
sha * > ../sha256.txt

say "== runner: $(uname -sm) | $RUNNER_OS $RUNNER_ARCH | ${ImageOS:-} ${ImageVersion:-}"
case $PLAT in
  linux)   say "cpu: $(grep -m1 -E 'model name' /proc/cpuinfo | cut -d: -f2)";;
  macos)   say "cpu: $(sysctl -n machdep.cpu.brand_string) | macOS $(sw_vers -productVersion)";;
  windows) say "cpu: $(powershell -NoProfile -Command '(Get-CimInstance Win32_Processor).Name' | tr -d '\r') | $(cmd //c ver | tr -d '\r' | grep -v '^$')";;
esac

say "== hashes vs GitHub digests"
ok=0; bad=0
for f in $(ls | grep -v '\.asc$'); do
  want=$(awk -F'\t' -v n=$f '$1==n{print $5}' ../assets.tsv); got=$(sha $f | awk '{print $1}')
  if [ "$want" = "$got" ]; then ok=$((ok+1)); else bad=$((bad+1)); say "HASH MISMATCH $f got=$got want=$want"; fi
done
say "hashes: $ok match, $bad mismatch"

say "== gpg (site key)"
if command -v gpg > /dev/null; then
  export GNUPGHOME=$(mktemp -d); gpg --batch --import ../libbitcoin.asc > /dev/null 2>&1
  g=0; b=0
  for f in $(ls | grep -v '\.asc$'); do
    if gpg --batch --status-fd 1 --verify $f.asc $f 2>/dev/null | grep -q GOODSIG; then g=$((g+1)); else b=$((b+1)); say "BAD/NO SIG $f"; fi
  done
  say "gpg: $g GOODSIG, $b not"
else say "gpg: not available"; fi

say "== selector"
S=./selector-$PLAT-$ARCH$EXT
say "selector: $($S < /dev/null 2>&1 | tr -d '\r'; echo " rc=$?")"
say "selector $SRV: $($S $SRV < /dev/null 2>&1 | tr -d '\r'; echo " rc=$?")"
say "selector --tags: $($S --tags < /dev/null 2>&1 | tr -d '\r' | tr '\n' ' '; echo " rc=$?")"
say "selector --latest: $($S --latest < /dev/null 2>&1 | tr -d '\r'; echo " rc=$?")"
say "selector bx $BX: $($S bx $BX < /dev/null 2>&1 | tr -d '\r'; echo " rc=$?")"
say "selector --bogus: $($S --bogus < /dev/null 2>&1 | tr -d '\r' | tr '\n' ' '; echo " rc=$?")"
REC=$($S < /dev/null 2>/dev/null | tr -d '\r')

say "== tiers: --version / --hardware"
for t in $TIERS; do
  b=$(name $t)
  v=$(./$b --version < /dev/null 2>&1); rc=$?; v=$(echo "$v" | tr -d '\r')
  h=$(./$b --hardware < /dev/null 2>&1); hrc=$?; h=$(echo "$h" | tr -d '\r')
  say "$b | version rc=$rc: $(echo "$v" | grep -m1 -E 'libbitcoin-server|lacks|rror' | tr -s ' .' ' ') | hardware rc=$hrc: $(echo "$h" | grep -E '^(build|platform)' | tr '\n' ' ')"
  echo "$v" > ../out/version-$b.txt; echo "$h" > ../out/hardware-$b.txt
done
say "-- full --version ($(name base)):"; ./$(name base) --version < /dev/null 2>&1 | tr -d '\r' | tee -a $OUT
say "-- full --hardware ($(name base)):"; ./$(name base) --hardware < /dev/null 2>&1 | tr -d '\r' | tee -a $OUT

say "== platform signatures"
case $PLAT in
  macos)
    for b in $(name base) selector-$PLAT-$ARCH bx-$PLAT-$ARCH; do
      say "$b codesign: $(codesign -dv --verbose=2 $b 2>&1 | grep -E '^(Signature|Authority|TeamIdentifier|Timestamp|Runtime Version|CodeDirectory)' | tr '\n' ' ')"
      say "$b spctl: $(spctl -a -t exec -vv $b 2>&1 | tr '\n' ' ')"
      say "$b syspolicy_check: $(syspolicy_check distribution $b 2>&1 | tr '\n' ' ' | cut -c1-300)"
      say "$b spctl(install): $(spctl -a -t install -vv $b 2>&1 | tr '\n' ' ')"
    done
    say "all tiers codesign verify: $(for t in $TIERS; do codesign -v $(name $t) 2>&1 > /dev/null && printf 'ok ' || printf 'FAIL(%s) ' $(name $t); done)";;
  windows)
    for b in $(name base) selector-$PLAT-$ARCH$EXT bx-$PLAT-$ARCH$EXT; do
      say "$b authenticode: $(powershell -NoProfile -Command "\$s = Get-AuthenticodeSignature .\\$b; \$s.Status.ToString() + ' | subject=' + \$s.SignerCertificate.Subject + ' | issuer=' + \$s.SignerCertificate.Issuer + ' | thumb=' + \$s.SignerCertificate.Thumbprint + ' | notBefore=' + \$s.SignerCertificate.NotBefore + ' notAfter=' + \$s.SignerCertificate.NotAfter + ' | timestamper=' + \$s.TimeStamperCertificate.Subject" | tr -d '\r')"
    done
    say "all tiers authenticode: $(for t in $TIERS; do printf '%s ' $(powershell -NoProfile -Command "(Get-AuthenticodeSignature .\\$(name $t)).Status" | tr -d '\r'); done)";;
  linux) say "n/a";;
esac

say "== bx"
say "bx --version: $(./bx-$PLAT-$ARCH$EXT --version < /dev/null 2>&1 | tr -d '\r' | tr '\n' ' ' | cut -c1-200)"
say "bx hardware:"; ./bx-$PLAT-$ARCH$EXT hardware < /dev/null 2>&1 | tr -d '\r' | tee -a $OUT
pass=0; fail=""
while IFS='|' read c in want; do
  want=$(printf %s "$want" | tr -d '\r')
  got=$(./bx-$PLAT-$ARCH$EXT $c $in < /dev/null 2>&1 | tr -d '\r' | head -1)
  [ "$got" = "$want" ] && pass=$((pass+1)) || fail="$fail $c(got:${got:0:50})"
done < ../bx-expected.txt
say "bx known answers: $pass/$(wc -l < ../bx-expected.txt | tr -d ' ') pass$fail"

say "== node: ${REC:-none} mainnet, maximum_height 2000, 90 s"
B=./$REC; [ -x "$B" ] || B=./$REC$EXT
if [ -n "$REC" ] && [ -x "$B" ]; then
  mkdir -p ../node && cd ../node
  N=$PWD; case $PLAT in windows) N=$(cygpath -w $PWD | sed 's#\\#/#g');; esac
  printf '[folders]\nstore = %s/store\nconsole = %s\nevents = %s\npeers = %s\n[node]\nmaximum_height = 2000\n[inbound]\nconnections = 0\n[outbound]\nconnections = 8\n[bitcoind]\nbind = 127.0.0.1:18443\nconnections = 4\n' "$N" "$N" "$N" "$N" > bs.cfg
  ../rel/$B --config bs.cfg --net mainnet --accept > run.log 2>&1 < /dev/null &
  pid=$!
  sleep 90
  say "rpc getblockcount: $(curl -s -m 10 -X POST -d '{"jsonrpc":"1.0","id":1,"method":"getblockcount","params":[]}' http://127.0.0.1:18443/ | tr -d '\r' | head -c 200)"
  if [ $PLAT = windows ]; then
    WINPID=$(cat /proc/$pid/winpid 2>/dev/null); say "stop(msys console): winpid=$WINPID: $(powershell -NoProfile -ExecutionPolicy Bypass -File ../ctrlc.ps1 ${WINPID:-$pid} 2>&1 | tr -d '\r' | tr '\n' ' ')"
    say "stop log: shutdown_marker=$(grep -c '== shutdown ==' run.log) stopped_ok=$(grep -c -i 'stopped successfully' run.log)"
    kill -0 $pid 2>/dev/null && { say "still alive, hard kill"; kill $pid; sleep 3; }
    # Second experiment: bs in its own fresh console, log to a second store dir.
    mkdir -p ../node2 && cd ../node2 && N2=$(cygpath -w $PWD | sed 's#\\#/#g')
    printf '[folders]\nstore = %s/store\nconsole = %s\nevents = %s\npeers = %s\n[node]\nmaximum_height = 2000\n[inbound]\nconnections = 0\n[outbound]\nconnections = 8\n' "$N2" "$N2" "$N2" "$N2" > bs.cfg
    say "stop(own console): $(powershell -NoProfile -ExecutionPolicy Bypass -File ../ctrlc4.ps1 "$(cygpath -w "$ROOT/rel/${REC%.exe}$EXT")" "$(cygpath -w "$PWD/bs.cfg")" 60 300 2>&1 | tr -d '\r' | tr '\n' ' ')"
    L=$(ls *.log 2>/dev/null | grep -v events | head -1); say "own-console log ($L): shutdown_marker=$(cat $L 2>/dev/null | grep -c '== shutdown ==') stopped_ok=$(cat $L 2>/dev/null | grep -c -i 'stopped successfully') lines=$(cat $L 2>/dev/null | wc -l)"
    cp $L $ROOT/out/node2-console.log 2>/dev/null; cp events.log $ROOT/out/node2-events.log 2>/dev/null; grep -n -E 'stopping|stopped|shutdown|close::|Press|Organized' $L | tr -d '\r' | cut -c1-160 | tee -a $OUT; cd ../node
  else
    kill -INT $pid; for i in $(seq 1 90); do kill -0 $pid 2>/dev/null || break; sleep 1; done
    wait $pid; say "stop: SIGINT, exit rc=$? after ${i}s, shutdown_marker=$(grep -c '== shutdown ==' run.log) stopped_ok=$(grep -c -i 'stopped successfully' run.log)"
  fi
  say "log: faults=$(grep -a -c -i -E 'fault|Illegal|Segmentation|Floating|Aborted|terminate called|exception' run.log) events=$(ls *events* 2>/dev/null | head -1) header_organized=$(cat *events* 2>/dev/null | grep -c header_organized) block_confirmed=$(cat *events* 2>/dev/null | grep -c block_confirmed) channel_opened=$(cat *events* 2>/dev/null | grep -c channel_opened)"
  say "seeding: $(grep -i -c 'seed' run.log) lines; $(grep -i -E 'seed|resolve|dns' run.log | tr -d '\r' | head -4 | cut -c1-140 | tr '\n' ';')"
  grep -v -E '_file\(|_table\(' run.log | tail -30 | tr -d '\r' | cut -c1-160 | tee -a $OUT
  grep -v -E '_file\(|_table\(' run.log | tail -300 > ../out/node-run.tail; rm -rf store
fi
say "== done"
