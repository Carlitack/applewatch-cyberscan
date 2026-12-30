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
rm -rf build/taps.xcresult
# ESSAIS : « TapTests/testUn TapTests/testDeux » pour n'en lancer que certains.
only=(); for t in ${ESSAIS:-}; do only+=("-only-testing:CyberWatchWatchUITests/$t"); done
xcodebuild test ${only[@]+"${only[@]}"} -project Apps/CyberWatch.xcodeproj -scheme "CyberWatch Watch App" -destination "platform=watchOS Simulator,id=$udid" \
  -derivedDataPath build/wdd -resultBundlePath build/taps.xcresult -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO > "$out/taps.log" 2>&1
code=$?
grep -E "^(COURONNE|LISTE)|error:|Test Case|Executed|\*\* TEST" "$out/taps.log" | sort -u
[ $code = 0 ] || tail -30 "$out/taps.log"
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
