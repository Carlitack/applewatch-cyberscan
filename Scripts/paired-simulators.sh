#!/bin/bash
# Installe les deux apps sur une paire iPhone / Apple Watch de simulateurs et capture leurs écrans.
# Usage : Scripts/paired-simulators.sh <dossier Build/Products>
set -euo pipefail
products=$1; out=shots; mkdir -p "$out"
phone_app="$products/Debug-iphonesimulator/CyberWatch.app"
watch_app="$phone_app/Watch/CyberWatch Watch App.app"
phone_rt=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys;print([r for r in json.load(sys.stdin)["runtimes"] if r["platform"]=="iOS" and r["isAvailable"]][-1]["identifier"])')
watch_rt=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys;print([r for r in json.load(sys.stdin)["runtimes"] if r["platform"]=="watchOS" and r["isAvailable"]][-1]["identifier"])')
watch_type=$(xcrun simctl list devicetypes -j | python3 -c 'import json,sys;t=[d["identifier"] for d in json.load(sys.stdin)["devicetypes"] if "Ultra" in d["name"]];print(next((x for x in t if "Ultra-2" in x),t[-1]))')
echo "Runtimes : $phone_rt / $watch_rt — montre : $watch_type"
phone=$(xcrun simctl create CW-iPhone com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max "$phone_rt")
watch=$(xcrun simctl create CW-Watch "$watch_type" "$watch_rt")
trap 'xcrun simctl shutdown "$phone"; xcrun simctl shutdown "$watch"; xcrun simctl delete "$phone" "$watch"' EXIT
pair=$(xcrun simctl pair "$watch" "$phone")
xcrun simctl pair_activate "$pair" || true
xcrun simctl boot "$phone" & xcrun simctl boot "$watch" & wait
xcrun simctl bootstatus "$phone" >/dev/null & xcrun simctl bootstatus "$watch" >/dev/null & wait
xcrun simctl install "$phone" "$phone_app"
xcrun simctl install "$watch" "$watch_app"
launch() {
  xcrun simctl launch --terminate-running-process "$phone" com.carlitack.cyberwatch -uiTesting
  xcrun simctl launch --terminate-running-process "$watch" com.carlitack.cyberwatch.watchkitapp
}
# Preuve de communication : l'app Watch n'écrit cet instantané qu'après réception d'un message de l'iPhone.
received() {
  local group content
  group=$(xcrun simctl get_app_container "$watch" com.carlitack.cyberwatch.watchkitapp groups 2>/dev/null | awk '/group.com.carlitack.cyberwatch/{print $NF}')
  # Lu en entier avant la recherche : avec pipefail, grep -q couperait plutil et ferait croire à une absence.
  content=$(plutil -p "$group/Library/Preferences/group.com.carlitack.cyberwatch.plist" 2>/dev/null) || return 1
  [[ $content == *snapshot* ]]
}
# Une paire neuve met jusqu'à quelques minutes à se connecter.
for _ in $(seq 30); do xcrun simctl list pairs | grep -A3 "$pair" | grep -q '(active, connected)' && break; sleep 3; done
xcrun simctl list pairs | grep -A3 "$pair"
swiftc Scripts/read-text.swift -o "$products/lire"
ok=0
# Une machine chargée met plus d'une minute à ouvrir les deux apps : les relancer trop tôt les empêcherait d'aboutir.
for _ in 1 2 3; do
  launch
  for _ in $(seq 30); do if received; then ok=1; break 2; fi; sleep 3; done
done
sleep 5
xcrun simctl io "$phone" screenshot "$out/paire-iphone.png"
xcrun simctl io "$watch" screenshot "$out/paire-watch.png"
for s in radar internet sites cve; do
  xcrun simctl launch --terminate-running-process "$watch" com.carlitack.cyberwatch.watchkitapp -cwScreen $s -cwSites apple.com,expired.badssl.com
  sleep 9
  xcrun simctl io "$watch" screenshot "$out/watch-$s.png"
done
# Télécommande du Plan 3D : l'état affiché au poignet vient de l'iPhone, par le vrai lien.
# La montre d'abord arrêtée : un message d'elle pendant la relance réveillerait l'app iPhone sans ces options.
xcrun simctl terminate "$watch" com.carlitack.cyberwatch.watchkitapp 2>/dev/null || true
xcrun simctl terminate "$phone" com.carlitack.cyberwatch 2>/dev/null || true
sleep 3
pid=$(xcrun simctl launch "$phone" com.carlitack.cyberwatch -uiTesting -cwSurvey scan | awk '{print $NF}')
echo "App iPhone lancée avec : $(ps -ww -o args= -p "$pid" | grep -o -- ' -.*' || echo 'aucune option')"
sleep 6
xcrun simctl launch --terminate-running-process "$watch" com.carlitack.cyberwatch.watchkitapp -cwScreen survey
survey=0; text=
for _ in $(seq 12); do
  sleep 5
  xcrun simctl io "$watch" screenshot "$out/paire-plan3d.png" 2>/dev/null || continue
  text=$("$products/lire" "$out/paire-plan3d.png") || continue
  # « Pièce 1 » ne peut venir que de l'iPhone : la montre ne connaît pas le scan.
  if [[ $text == *Pi?ce\ 1* ]]; then survey=1; break; fi
done
echo "PLAN 3D au poignet : $(tr '\n' '|' <<< "$text")"
received && ok=1
if [ $ok = 1 ]; then
  echo "WATCHCONNECTIVITY: instantané de l'iPhone reçu par la montre"
else
  for d in "$phone" "$watch"; do
    xcrun simctl spawn "$d" log show --last 4m --style compact --predicate 'subsystem == "com.apple.wcd" OR subsystem == "com.apple.WatchConnectivity"' 2>/dev/null | cut -c1-260 | tail -40 || true
  done
  echo "error: WATCHCONNECTIVITY: aucun instantané reçu sur la paire de simulateurs"
  exit 1
fi
if [ $survey = 0 ]; then echo "error: PLAN 3D: la montre n'affiche pas l'état du scan de l'iPhone"; exit 1; fi
