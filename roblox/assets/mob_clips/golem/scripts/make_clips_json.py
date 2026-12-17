"""Writes clips.json for the extra golem clips (reads the key count + length back from golem_extra.glb)."""
import json
import os

import glb_check as g

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
FPS = 30
CLIPS = {
    "slam": {"impact_s": 1.0, "impact_frame": 30,
             "notes": "Boss big move. Crouch (arms swing back) 3-16, explosive takeoff 16-21, small heavy hop (apex f24, arms flung up + wide), "
                      "drops and lands at f30 with BOTH fists and BOTH feet hitting the ground together, whole-body squash 30-32 (fists sink ~4 cm), "
                      "held down 32-41, heaves back up 41-51, settles to idle frame 0 at 57. In place (no travel)."},
    "shockwave": {"impact_s": [1.0, 1.45, 1.9, 2.35], "impact_frame": [30, 43.5, 57, 70.5],
                  "notes": "Alternating ground pounds R, L, R, L. Big right wind-up 0-26. Each pound is a 2-frame strike; the fist touches the ground "
                           "on the key at or just before the event (f30, f43, f57, f70) and is still driving in on the next key, so at 1.45 s / 2.35 s "
                           "(half frames at 30 fps) the fist is on the ground. Hips drop + chest pitches/rolls/twists into every pound; the other arm "
                           "rises on each pound as the next wind-up. Recovers 72-90, ends on idle frame 0."},
    "summon": {"impact_s": 0.85, "impact_frame": 25.5,
               "notes": "Drops onto the RIGHT knee (right foot steps back, toes tucked) 3-13, left knuckles brace on the floor, right hand rears up "
                        "13-17 and plunges into the floor 17-20 (fist buried ~0.27 m), grinds 20-25, and at 0.85 s (between f25 buried and f26 out) "
                        "rips it up + back out of the ground to a raised claw (f31), holds 31-34, rises 34-45 (right foot steps back in), idle 0 at 48."},
    "roar": {"notes": "Phase-transition roar, no impact. Brace/hunch 3-10, chest beats right (f13) and left (f17-18), arms flung wide + up with the "
                      "head thrown back and the jaw wide 19-25, roar held with a tremble 25-40, settles 40-54 to idle frame 0."},
    "hit": {"notes": "Hit reaction: sharp snap back 0-3 (hips/chest/head back, arms flung, arms lag 1 frame), softer settle 3-12, ends on idle frame 0."},
    "spawn": {"notes": "Emerge: starts folded low (hips down 0.5 m, chest folded forward, head tucked, knuckles on the ground) - NOT idle frame 0 at "
                       "the start. Stirs 0-3, pushes off 3-8, unfolds 8-18 (hips lead, chest then head + arms lag), small overshoot at 18, "
                       "lands exactly on idle frame 0 at 24."},
}

js, b = g.load(os.path.join(ROOT, "golem_extra.glb"))
an = g.anims(js, b)
out = {}
for nm, d in CLIPS.items():
    t = next(iter(an[nm].values()))[0]
    e = {"frames": int(len(t)), "last_frame": int(len(t)) - 1, "length_s": round(float(t[-1]), 4), "fps": FPS}
    for k in ("impact_s", "impact_frame"):
        if k in d:
            e[k] = d[k]
    e["start_pose"] = "folded (see notes)" if nm == "spawn" else "idle frame 0"
    e["end_pose"] = "idle frame 0"
    e["notes"] = d["notes"]
    out[nm] = e
with open(os.path.join(ROOT, "clips.json"), "w", encoding="utf-8") as fh:
    json.dump(out, fh, indent=1)
print("clips.json", {k: (v["frames"], v["length_s"], v.get("impact_s")) for k, v in out.items()})
