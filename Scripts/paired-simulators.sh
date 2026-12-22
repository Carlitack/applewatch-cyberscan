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
xcrun simctl pair "$watch" "$phone"
xcrun simctl boot "$phone" & xcrun simctl boot "$watch" & wait
xcrun simctl bootstatus "$phone" >/dev/null & xcrun simctl bootstatus "$watch" >/dev/null & wait
xcrun simctl install "$phone" "$phone_app"
xcrun simctl install "$watch" "$watch_app"
xcrun simctl launch "$phone" com.carlitack.cyberwatch -uiTesting
xcrun simctl launch "$watch" com.carlitack.cyberwatch.watchkitapp
sleep 25
xcrun simctl io "$phone" screenshot "$out/paire-iphone.png"
xcrun simctl io "$watch" screenshot "$out/paire-watch.png"
# Preuve de communication : l'app Watch n'écrit cet instantané qu'après réception d'un message de l'iPhone.
group=$(xcrun simctl get_app_container "$watch" com.carlitack.cyberwatch.watchkitapp groups | awk '/group.com.carlitack.cyberwatch/{print $NF}')
plist="$group/Library/Preferences/group.com.carlitack.cyberwatch.plist"
if [ -n "$group" ] && plutil -p "$plist" 2>/dev/null | grep -q snapshot; then
  echo "WATCHCONNECTIVITY: instantané de l'iPhone reçu par la montre"
else
  echo "::warning::WATCHCONNECTIVITY: aucun instantané reçu sur la paire de simulateurs"
fi
