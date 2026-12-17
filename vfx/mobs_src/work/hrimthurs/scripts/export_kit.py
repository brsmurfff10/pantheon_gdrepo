"""Exports the Hrimthurs kit into the Pantheon mirror (vfx/mobs_src) with Myth's own exporters.

Myth's vfx/mobs_ref/export_mobs.py, export_mob_fx.py and vfx/shared/godot_export.py are READ (never
written); their game-root constant is swapped for the mirror root and the hrimthurs spec injected.

  blender -b --factory-startup -P export_kit.py -- mob
  blender -b --factory-startup -P export_kit.py -- fx attack
  blender -b --factory-startup -P export_kit.py -- fx death
"""
import os
import sys

MYTH_VFX = r"C:\Users\lucas\OneDrive\Documents\myth_gamedev\vfx"
MIRROR = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\vfx\mobs_src"
WORK = os.path.join(MIRROR, "work", "hrimthurs")
MYTH_GAME_LIT = r'GAME = r"C:\Users\lucas\OneDrive\Documents\myth_gamedev\myth-arpg"'
GAME_LINE = 'GAME = os.path.join(os.path.dirname(VFX), "myth-arpg")'
NEW_GAME = "GAME = %r" % MIRROR
SPEC = ('MOBS["hrimthurs"] = {"folder": %r, "blend": "hrimthurs_toon.blend", "rig": "HRT_Idle_Rig", '
        '"attack_rig": "HRT_Attack_Rig", "fwd": (1, 0, 0), "clips": {"idle": "hrimthurs_idle", "walk": "hrimthurs_roam", '
        '"run": "hrimthurs_move", "attack": "hrimthurs_attack", "death": "hrimthurs_death"}}\n') % WORK


def sub(src, a, b):
    assert a in src, a[:60]
    return src.replace(a, b, 1)


argv = sys.argv[sys.argv.index("--") + 1:]
mode = argv[0]
mobs_py = os.path.join(MYTH_VFX, "mobs_ref", "export_mobs.py")
ge_py = os.path.join(MYTH_VFX, "shared", "godot_export.py")

if mode == "mob":
    src = open(mobs_py, encoding="utf-8").read()
    src = sub(src, GAME_LINE, NEW_GAME)
    src = sub(src, "args = sys.argv", SPEC + "args = sys.argv")
    src = sub(src, '_src = open(os.path.join(VFX, "shared", "godot_export.py"), encoding="utf-8").read()',
              '_src = open(os.path.join(VFX, "shared", "godot_export.py"), encoding="utf-8").read().replace(%r, %r)' % (MYTH_GAME_LIT, NEW_GAME))
    sys.argv = [sys.argv[0], "--", "hrimthurs"]
    g = {"__name__": "__main__", "__file__": mobs_py}
    exec(compile(src, mobs_py, "exec"), g)
else:
    role = argv[1]
    fx_py = os.path.join(MYTH_VFX, "mobs_ref", "export_mob_fx.py")
    src = open(fx_py, encoding="utf-8").read()
    src = sub(src, GAME_LINE, NEW_GAME)
    src = sub(src, 'MOBS = g["MOBS"]\n', 'MOBS = g["MOBS"]\n' + SPEC)
    src = sub(src, 'bpy.ops.wm.open_mainfile(filepath=os.path.join(VFX, spec["folder"], spec["folder"][4:-5] + "_toon.blend"))',
              'bpy.ops.wm.open_mainfile(filepath=os.path.join(spec["folder"], spec["blend"]))')
    src = sub(src, 'exec(compile(open(eg["__file__"], encoding="utf-8").read(), eg["__file__"], "exec"), eg)',
              'exec(compile(open(eg["__file__"], encoding="utf-8").read().replace(%r, %r), eg["__file__"], "exec"), eg)' % (MYTH_GAME_LIT, NEW_GAME))
    sys.argv = [sys.argv[0], "--", "hrimthurs", role]
    g = {"__name__": "__main__", "__file__": fx_py}
    exec(compile(src, fx_py, "exec"), g)
