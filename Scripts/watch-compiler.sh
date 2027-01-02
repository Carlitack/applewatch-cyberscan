#!/bin/bash
# Un compilateur bloqué tourne des heures sans rien dire : au bout de 14 minutes, montre ce qu'il fait, puis l'arrête.
# Usage : Scripts/watch-compiler.sh & avant xcodebuild.
set -u
sleep "${1:-840}"
echo "error: le compilateur est bloqué"
for p in $(ps -Ao pid,pcpu,comm | awk '/swift-frontend/ && $2 > 40 { print $1 }' | head -3); do
  echo "error: processus $p : $(ps -o etime=,args= -p "$p" -ww | grep -oE '^ *[0-9:-]+|-primary-file [^ ]+|-module-name [^ ]+' | tr '\n' ' ' | cut -c1-1500)"
  sample "$p" 3 -mayDie 2>/dev/null | grep -E '^ +[+!:| ]*[0-9]+ ' | head -70 | cut -c1-200
done
pkill -9 swift-frontend; pkill xcodebuild
