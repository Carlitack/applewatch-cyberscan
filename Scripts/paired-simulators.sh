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
# Lu par l'app iPhone (SurveyModel.followDemonstration) : « scan » y ouvre un scan inventé.
order="$(xcrun simctl get_app_container "$phone" com.carlitack.cyberwatch data)/Library/cwSurvey"
echo attendre > "$order"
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
for s in radar plans; do
  xcrun simctl launch --terminate-running-process "$watch" com.carlitack.cyberwatch.watchkitapp -cwScreen $s
  sleep 9
  xcrun simctl io "$watch" screenshot "$out/watch-$s.png"
done
# Télécommande du Plan 3D, comme en vrai : la montre est déjà sur l'écran quand un scan s'ouvre sur l'iPhone.
wake() { xcrun simctl launch --terminate-running-process "$watch" com.carlitack.cyberwatch.watchkitapp -cwScreen survey; }
wake
survey=0; text=
# Attend que la montre affiche le texte voulu, qui ne peut venir que de l'iPhone.
shows() {
  for _ in $(seq 18); do
    sleep 3
    xcrun simctl io "$watch" screenshot "$out/$1.png" 2>/dev/null || continue
    text=$("$products/lire" "$out/$1.png") || continue
    # Motif voulu, sans guillemets. shellcheck disable=SC2053
    [[ $text == $2 ]] && return 0
  done
  return 1
}
# Une montre simulée s'endort : heure figée et liaison coupée, comme un poignet baissé. La rouvrir la réveille.
awake=0
for _ in 1 2 3; do
  if shows paire-plan3d-avant "*Scanner*"; then awake=1; break; fi
  echo "Montre endormie, rouverte : $(tr '\n' '|' <<< "$text")"; wake
done
if [ $awake = 1 ]; then echo "PLAN 3D : la montre attend un scan"; else echo "PLAN 3D avant le scan : $(tr '\n' '|' <<< "$text")"; fi
echo scan > "$order"
if shows paire-plan3d "*Pi*ce 1*"; then survey=1
else
  echo "Montre endormie pendant le scan, rouverte : $(tr '\n' '|' <<< "$text")"; wake
  if shows paire-plan3d "*Pi*ce 1*"; then survey=1; fi
fi
echo "Scan inventé sur l'iPhone : $(cat "$order")"
echo "App iPhone : $(pgrep -fl 'CyberWatch.app/CyberWatch' | cut -c1-20,80-400 || echo arrêtée)"
xcrun simctl io "$phone" screenshot "$out/paire-iphone-apres.png" 2>/dev/null || true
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
