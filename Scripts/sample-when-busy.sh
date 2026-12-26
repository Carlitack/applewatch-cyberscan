#!/bin/bash
# Garde la pile d'un programme qui occupe le processeur plus de quatre secondes : une app figée ne dit pas où.
# Usage : Scripts/sample-when-busy.sh <programme> <dossier>
busy=0; kept=0
while sleep 2; do
  pid=$(pgrep -nx "$1") || { busy=0; continue; }
  cpu=$(ps -o %cpu= -p "$pid" | tr ',' '.' | cut -d. -f1 | tr -d ' ')
  echo "$(date +%T) $pid ${cpu:-0}%" >> "$2/cpu.txt"
  if [ "${cpu:-0}" -ge 60 ]; then busy=$((busy + 1)); else busy=0; fi
  if [ $busy -ge 2 ] && [ $kept -lt 6 ]; then
    kept=$((kept + 1)); busy=0
    sample "$pid" 2 -file "$2/pile-$kept.txt" >/dev/null 2>&1 || true
  fi
done
