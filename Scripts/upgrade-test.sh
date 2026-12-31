#!/bin/bash
# Installe une ancienne version, y écrit une donnée, installe la version courante par-dessus et vérifie que la donnée est reprise
# et que l'ancienne base n'a pas bougé : elle n'est effacée que si l'utilisateur le demande.
# Usage, sur un Mac : Scripts/upgrade-test.sh commit [commit…]
set -uo pipefail
cd "$(dirname "$0")/.."
root=$PWD; out=$root/build/upgrade; mkdir -p "$out"; id=com.carlitack.cyberwatch
git fetch -q --unshallow 2>/dev/null || true
udid=$(xcrun simctl list devices available -j | python3 -c "
import json,sys
print([x['udid'] for v in json.load(sys.stdin)['devices'].values() for x in v if x['name']=='iPhone 17 Pro Max'][-1])")
xcrun simctl bootstatus "$udid" -b > /dev/null
build() { # dossier, nom
  (cd "$1" && xcodebuild build -project Apps/CyberWatch.xcodeproj -scheme CyberWatch -configuration Debug -destination "platform=iOS Simulator,id=$udid" \
    -derivedDataPath "$root/build/udd-$2" CODE_SIGNING_ALLOWED=NO) > "$out/build-$2.log" 2>&1 || { grep "error:" "$out/build-$2.log" | sort -u; return 1; }
  find "$root/build/udd-$2/Build/Products/Debug-iphonesimulator" -maxdepth 1 -name 'CyberWatch.app'
}
db() { find "$(xcrun simctl get_app_container "$udid" $id data)" -name "$1.store" | head -1; }
run() { xcrun simctl launch --terminate-running-process "$udid" $id > /dev/null; sleep 12; xcrun simctl io "$udid" screenshot "$out/$1.png" > /dev/null 2>&1; xcrun simctl terminate "$udid" $id; sleep 1; }
new=$(build "$root" courant) || { echo "$new"; exit 1; }
bad=0
for c in "$@"; do
  rm -rf "build/wt-$c"; git worktree add -f "build/wt-$c" "$c" > /dev/null 2>&1 || { echo "ÉCHEC   $c introuvable"; bad=1; continue; }
  old=$(build "$root/build/wt-$c" "$c") || { echo "ÉCHEC   $c ne compile pas"; bad=1; continue; }
  xcrun simctl uninstall "$udid" $id 2>/dev/null
  xcrun simctl install "$udid" "$old"; run "$c-avant"
  sqlite3 "$(db CyberWatch)" "UPDATE ZAPPLICATIONSETTINGS SET ZRETENTIONDAYS=77; PRAGMA wal_checkpoint(TRUNCATE);" > /dev/null
  before=$(shasum < "$(db CyberWatch)")
  xcrun simctl install "$udid" "$new"; run "$c-apres"
  days=$(sqlite3 "$(db Carnet)" "SELECT ZRETENTIONDAYS FROM ZAPPLICATIONSETTINGS"); after=$(shasum < "$(db CyberWatch)")
  if [ "$days" = 77 ] && [ "$before" = "$after" ]; then echo "OK      $c → courant"; else echo "ÉCHEC   $c → courant (jours=$days, ancienne base $([ "$before" = "$after" ] && echo intacte || echo modifiée))"; bad=1; fi
done
exit $bad
