#!/bin/bash
# Ouvre chaque écran de la montre dans le simulateur et vérifie que l'app est vivante ET répond (une app figée a passé ce test pendant plusieurs versions).
# Usage, sur un Mac : Scripts/watch-smoke.sh écran[:démonstration] [écran…]
set -uo pipefail
cd "$(dirname "$0")/.."
id=com.carlitack.cyberwatch.watchkitapp; out=$PWD/build/watch; mkdir -p "$out"
udid=$(xcrun simctl list devices available -j | python3 -c "
import json,sys
d=json.load(sys.stdin)['devices']
w=[x for k,v in d.items() if 'watchOS' in k for x in v]
w.sort(key=lambda x:'Ultra' in x['name'])
print(w[-1]['udid'] if w else '')")
[ -n "$udid" ] || { echo "Aucun simulateur Apple Watch"; exit 1; }
xcrun simctl list devices | grep "$udid"
xcodebuild build -project Apps/CyberWatch.xcodeproj -scheme "CyberWatch Watch App" -configuration Debug \
  -destination "platform=watchOS Simulator,id=$udid" -derivedDataPath build/wdd CODE_SIGNING_ALLOWED=NO > "$out/build.log" 2>&1 \
  || { grep "error:" "$out/build.log" | sort -u; tail -20 "$out/build.log"; exit 1; }
app=$(find build/wdd/Build/Products -maxdepth 2 -path '*watchsimulator*' -name '*.app' | head -1)
# Une fonction qui écrit hors de sa place ferme l'app plus tard, ailleurs : on le dit ici, sans arrêter les captures.
if [ "$(uname -m)" = arm64 ]; then
  bin="$app/$(plutil -extract CFBundleExecutable raw "$app/Info.plist")"
  [ ! -f "$bin.debug.dylib" ] || bin="$bin.debug.dylib"
  python3 -I Scripts/async-frames.py "$bin" || echo "::warning::mémoire réservée trop petite, voir ci-dessus"
fi
# Le simulateur désinstalle l'app six minutes après l'avoir installée, en plein essai. Cause probable : son jumelage avec un iPhone simulé qui n'a pas la nôtre.
for p in $(xcrun simctl list pairs -j | python3 -c "
import json,sys
print(*[k for k,v in json.load(sys.stdin)['pairs'].items() if v['watch']['udid']==sys.argv[1]])" "$udid"); do echo "Jumelage retiré : $p"; xcrun simctl unpair "$p"; done
xcrun simctl bootstatus "$udid" -b > /dev/null
xcrun simctl install "$udid" "$app" || exit 1
for s in microphone location motion; do xcrun simctl privacy "$udid" grant $s $id 2>&1 | head -1; done
data=$(xcrun simctl get_app_container "$udid" $id data)
bad=0
for s in "$@"; do
  demo=aucune; [ "${s#*:}" = "$s" ] || demo=${s#*:}
  pid=$(xcrun simctl launch --terminate-running-process "$udid" $id -cwScreen "${s%%:*}" -cwDemo "$demo" | awk '{print $NF}')
  sleep 8
  xcrun simctl io "$udid" screenshot "$out/${s/:/-}.png" > /dev/null 2>&1
  # Jusqu'à 20 s de grâce : un simulateur lent se rattrape, une app figée jamais. Le retard est affiché.
  late=0
  while :; do
    beat=$(stat -f %m "$data/tmp/battement" 2>/dev/null || echo 0)
    [ $(( $(date +%s) - beat )) -le 4 ] || [ $late -ge 20 ] && break
    sleep 1; late=$((late + 1))
  done
  if [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; then echo "PLANTÉ  $s"; bad=1
  elif [ $(( $(date +%s) - beat )) -gt 4 ]; then echo "FIGÉ    $s"; bad=1
  elif [ $late -gt 0 ]; then echo "OK      $s (en retard de $late s)"
  else echo "OK      $s"; fi
done
sleep 5
find ~/Library/Logs/DiagnosticReports -name '*.ips' -newer "$out/build.log" -exec cp {} "$out/" \; 2>/dev/null
ls "$out"
exit $bad
