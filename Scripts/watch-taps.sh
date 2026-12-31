#!/bin/bash
# Appuie sur les boutons de la montre dans le simulateur (Apps/CyberWatch-WatchUITests). À lancer après watch-smoke.sh, dont il reprend la compilation.
# Les photos aériennes viennent des vrais services : il faut Internet. Usage, sur un Mac : Scripts/watch-taps.sh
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
xcrun simctl bootstatus "$udid" -b > /dev/null
xcrun simctl privacy "$udid" grant location $id
# Lieu public : la tour Eiffel.
xcrun simctl location "$udid" set 48.85837,2.294481
rm -rf build/taps.xcresult; touch build/taps.debut; began=$(date '+%Y-%m-%d %H:%M:%S')
# ESSAIS : « TapTests/testUn TapTests/testDeux » pour n'en lancer que certains. PASSAGES : les répète, pour un échec rare.
only=(); for t in ${ESSAIS:-}; do only+=("-only-testing:CyberWatchWatchUITests/$t"); done
[ "${PASSAGES:-1}" = 1 ] || only+=(-test-iterations "$PASSAGES")
xcodebuild test ${only[@]+"${only[@]}"} -project Apps/CyberWatch.xcodeproj -scheme "CyberWatch Watch App" -destination "platform=watchOS Simulator,id=$udid" \
  -derivedDataPath build/wdd -resultBundlePath build/taps.xcresult -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO > "$out/taps.log" 2>&1
code=$?
grep -E "^COURONNE|error:|Test Case|Executed|\*\* TEST" "$out/taps.log" | sort -u
# Une app fermée toute seule ne laisse qu'un « bouton introuvable » : son rapport dit où. macOS met quelques secondes à l'écrire.
[ $code = 0 ] || { tail -30 "$out/taps.log"; sleep 10; }
find ~/Library/Logs/DiagnosticReports -name '*.ips' -newer build/taps.debut -exec cp {} "$out/" \; 2>/dev/null
# Sans rapport, l'app a été arrêtée de l'extérieur : le journal du simulateur dit par qui, et pourquoi.
[ $code = 0 ] || xcrun simctl spawn "$udid" log show --start "$began" --style compact \
  --predicate "(process IN {'runningboardd','Carousel','launchd_sim','ReportCrash','assertiond'} AND eventMessage CONTAINS 'cyberwatch') OR (process BEGINSWITH 'CyberWatch' AND messageType >= 16) OR (process IN {'installcoordinationd','appconduitd','CoreSimulatorBridge','nanoregistryd'} AND (eventMessage CONTAINS 'cyberwatch' OR eventMessage CONTAINS[c] 'uninstall'))" 2>&1 | tail -n 20000 | gzip > "$out/simulateur.log.gz"
xcrun xcresulttool export attachments --path build/taps.xcresult --output-path build/taps > /dev/null 2>&1
python3 - "$out" <<'P'
import json,re,shutil,sys
try:
    for t in json.load(open('build/taps/manifest.json')):
        for a in t['attachments']:
            shutil.copy('build/taps/'+a['exportedFileName'], f"{sys.argv[1]}/appui-{re.sub(r'[^A-Za-z0-9-]+', '-', a['suggestedHumanReadableName'].split('_')[0])}.png")
except Exception as e: print('captures:', e)
P
exit $code
