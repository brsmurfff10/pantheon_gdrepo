#!/bin/sh
# Rebuild golem_extra.blend, export golem_extra.glb, verify against the shipped golem.glb, render the sheets.
#   sh scripts/make_all.sh [nosheets]
set -e
cd "$(dirname "$0")/.."
B="C:/corsairgarbage/C/Program Files (x86)/Steam/steamapps/common/Blender/blender.exe"
SHIPPED="C:/Users/lucas/OneDrive/Documents/myth_gamedev/myth-arpg/assets/models/mobs/golem/golem.glb"
"$B" -b --factory-startup -P scripts/build.py > build.log 2>&1
rm -f golem_extra.blend1
"$B" -b --factory-startup --python scripts/export_extra.py > export.log 2>&1
python scripts/glb_check.py "$SHIPPED" golem_extra.glb
python scripts/rotsteps.py golem_extra.glb 45 slam,shockwave,summon,roar,hit,spawn
python scripts/make_clips_json.py
if [ "$1" != "nosheets" ]; then
  "$B" -b golem_extra.blend -P scripts/render_sheets.py -- render 640 Slam,Shockwave,Summon,Roar,Hit,Spawn > render.log 2>&1
  grep "^sheet" render.log
fi
