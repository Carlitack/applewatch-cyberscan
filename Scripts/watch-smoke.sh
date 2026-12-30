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
  beat=$(stat -f %m "$data/tmp/battement" 2>/dev/null || echo 0)
  if [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; then echo "PLANTÉ  $s"; bad=1
  elif [ $(( $(date +%s) - beat )) -gt 4 ]; then echo "FIGÉ    $s"; bad=1
  else echo "OK      $s"; fi
done
sleep 5
find ~/Library/Logs/DiagnosticReports -name '*.ips' -newer "$out/build.log" -exec cp {} "$out/" \; 2>/dev/null
ls "$out"
exit $bad
