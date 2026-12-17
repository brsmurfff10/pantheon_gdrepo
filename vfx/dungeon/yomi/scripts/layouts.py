"""Yomi Shrine layouts (Trials realm 3): hand-placed rooms and corridors on the 3 m cell grid.

Reuses the Necropolis assembler (vfx/dungeon/necropolis/scripts/layouts.py, loaded read-only as `necro_layouts`): the
same room / corridor authoring (R, C), door finding, walls, gates, fork plinths, collision, semantics and validation,
so the output follows the same layout contract and room-kind sequence rules. Yomi overrides only the dressing:
  * room `style`: "hall" (stone flags), "wood" (cedar board hall), "garden" (a courtyard of raked gravel and moss
    framed by an engawa boardwalk along its walls), "ruin" (cracked flags, leaves and fallen roof);
  * corridor `style`: "stone", "torii" (a run of vermilion torii gates down its straights), "engawa" (boardwalk);
  * automatic decor: wall lanterns, stone lanterns (some burning blue onibi), red leaf drifts and litter.
Authoring units: CELLS (see the Necropolis layouts.py docstring).
"""
import importlib.util
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import yomi_common  # noqa: E402,F401  (puts the Necropolis scripts on sys.path)
from yomi_common import CELL  # noqa: E402

_spec = importlib.util.spec_from_file_location("necro_layouts", os.path.join(yomi_common.NECRO, "layouts.py"))
NL = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(NL)

N4, TALL_FACE, WALL_H, ROOM_H = NL.N4, NL.TALL_FACE, NL.WALL_H, NL.ROOM_H
m, greedy_rects = NL.m, NL.greedy_rects


def R(id, kind, x0, y0, w, h, style="hall", **kw):
    d = NL.R(id, kind, x0, y0, w, h, **kw)
    d["style"] = style
    return d


def C(id, frm, to, w, pts, alcoves=(), decor=(), style="stone"):
    d = NL.C(id, frm, to, w, pts, alcoves, decor)
    d["style"] = style
    return d


# ====================================================================== the layouts
def layout_a():
    """A: the torii ascent. North-east up a torii-lined road from the stair, a red-pillared hall, a fork between a
    cedar sutra hall (west) and a moss courtyard with a koi pond (east), a graveyard hall, the bell-tower elite, then a
    fork west (stone garden) / east (cedar hall) and the bone throne at the top."""
    rooms = [
        R("R0", "Start", 4, 2, 10, 8, style="garden", braziers=False,
          decor=[("entrance_0", 1.5, 4.0, -90), ("brazier_1", 3.0, 1.2, 0), ("brazier_1", 3.0, 6.8, 0), ("statue_komainu", 8.5, 1.5, 0),
                 ("rock_shimenawa", 8.5, 5.8, 0), ("jizo_0", 6.0, 0.6, 0)],
          spawns=[(5.0, 3.5), (5.0, 5.0), (6.5, 3.5), (6.5, 5.0)]),
        R("R1", "Combat", 14, 18, 14, 11, cut=[(0, 8, 3, 3), (11, 8, 3, 3)],
          pillars=[(3.5, 2.5, "pillar_0"), (10.5, 2.5, "pillar_0"), (3.5, 7.5, "pillar_0"), (10.5, 7.5, "pillar_0")],
          big=("floor_big_4x4", 7, 5), decor=[("statue_komainu", 1.0, 5.0, -90), ("taru_0", 13.0, 1.0, 0),
                                              ("urn_0", 7.0, 10.4, 0), ("rubble_0", 1.5, 1.2, 30)]),
        R("F1", "Fork", 34, 20, 6, 7, braziers=False, decor=[("brazier_2", 5.0, 0.8, 0), ("urn_1", 0.6, 6.4, 0)]),
        R("R2a", "Combat", 16, 33, 15, 12, style="wood",
          pillars=[(x, y, "pillar_1") for x in (3.5, 11.5) for y in (3.0, 9.0)],
          decor=[("jizo_0", 7.5, 0.6, 0), ("taru_0", 1.2, 10.8, 0), ("urn_1", 13.4, 11.4, 0),
                 ("urn_0", 1.0, 1.0, 0)]),
        R("R2b", "Combat", 42, 28, 14, 14, style="garden", pit=(7, 7),
          decor=[("maple_0", 2.0, 12.0, 0), ("maple_0", 12.0, 12.0, 0), ("rock_shimenawa", 12.2, 2.0, 0), ("brazier_0", 1.5, 2.0, 0),
                 ("brazier_0", 12.5, 9.5, 0)]),
        R("R3", "Choice", 36, 48, 8, 8, style="garden",
          decor=[("statue_komainu", 1.0, 6.5, -90), ("statue_komainu", 7.0, 6.5, 90), ("maple_0", 1.5, 1.5, 0), ("urn_0", 7.4, 0.6, 0)]),
        R("R4", "Combat", 32, 60, 16, 12, style="ruin",
          pillars=[(4.5, 3.5, "pillar_2"), (11.5, 3.5, "pillar_0"), (4.5, 8.5, "pillar_0"), (11.5, 8.5, "pillar_2")],
          decor=[("grave_0", 2.0, 11.0, 0), ("grave_0", 14.0, 11.0, 0), ("rubble_1", 13.5, 6.0, 90), ("jizo_0", 4.0, 11.4, 180),
                 ("rubble_0", 14.5, 1.5, 0)]),
        R("R5", "Elite", 14, 75, 16, 13,
          pillars=[(4.5, 3.5, "pillar_0"), (11.5, 3.5, "pillar_0"), (4.5, 9.5, "pillar_0"), (11.5, 9.5, "pillar_0")],
          big=("floor_big_4x4", 8, 6.5), decor=[("bell_0", 1.0, 8.0, -90), ("statue_komainu", 1.0, 3.5, -90), ("statue_komainu", 15.0, 3.5, 90),
                                                ("brazier_2", 1.0, 11.5, 0), ("brazier_2", 15.0, 11.5, 0)]),
        R("F2", "Fork", 18, 91, 7, 6, braziers=False, decor=[("rock_shimenawa", 3.5, 4.5, 0)]),
        R("R6a", "Combat", 2, 100, 13, 11, style="garden",
          decor=[("maple_0", 2.0, 9.0, 0), ("rock_shimenawa", 10.5, 8.5, 0), ("brazier_0", 3.5, 1.5, 0), ("brazier_0", 1.2, 6.0, 0),
                 ("urn_1", 12.4, 0.6, 0)]),
        R("R6b", "Combat", 28, 100, 13, 12, style="wood", cut=[(10, 9, 3, 3)],
          pillars=[(3.5, 3.5, "pillar_1"), (9.5, 3.5, "pillar_1"), (3.5, 8.5, "pillar_1")],
          big=("floor_big_2x2", 6.5, 6.0), decor=[("taru_0", 1.0, 11.0, 0), ("jizo_0", 12.4, 5.0, 90), ("urn_0", 12.4, 0.6, 0)]),
        R("R7", "Choice", 17, 116, 8, 8, decor=[("statue_komainu", 1.0, 6.5, -90), ("statue_komainu", 7.0, 6.5, 90), ("urn_1", 0.6, 0.6, 0),
                                                 ("urn_0", 7.4, 0.6, 0)]),
        R("Boss", "Boss", 12, 130, 18, 18, pillars=[(3.5, 4.5, "pillar_0"), (14.5, 4.5, "pillar_0"), (3.5, 10.5, "pillar_0"), (14.5, 10.5, "pillar_0")],
          decor=[("boss_dais", 9.0, 14.0, 180), ("brazier_1", 1.5, 1.5, 0), ("brazier_1", 16.5, 1.5, 0), ("brazier_2", 1.5, 16.5, 0),
                 ("brazier_2", 16.5, 16.5, 0), ("maple_0", 2.0, 8.0, 0), ("maple_0", 16.0, 8.0, 0), ("grave_0", 4.0, 16.8, 0), ("grave_0", 14.5, 16.8, 0)],
          big=[("floor_big_4x4", 9, 8), ("floor_big_2x2", 9, 3)], braziers=False, nmobs=10),
    ]
    corridors = [
        C("C1", "R0", "R1", 3, [(9, 10), (9, 14), (20, 14), (20, 17)], style="torii"),
        C("C2", "R1", "F1", 3, [(28, 23), (33, 23)]),
        C("C3", "F1", "R2a", 3, [(36, 27), (36, 38), (31, 38)], style="torii",
          alcoves=[(2, [(36, 33), (40, 33)], [("jizo_0", 39.4, 33.0, -90)])]),
        C("C4", "F1", "R2b", 3, [(40, 23), (46, 23), (46, 27)], style="engawa"),
        C("C5", "R2a", "R3", 3, [(23, 45), (23, 52), (35, 52)], style="torii"),
        C("C6", "R2b", "R3", 3, [(49, 42), (49, 52), (44, 52)], style="engawa"),
        C("C7", "R3", "R4", 3, [(40, 56), (40, 59)]),
        C("C8", "R4", "R5", 3, [(31, 66), (24, 66), (24, 74)], style="torii",
          alcoves=[(2, [(24, 69), (20, 69)], [("grave_0", 20.5, 70.0, 0)])]),
        C("C9", "R5", "F2", 3, [(21, 88), (21, 90)]),
        C("C10", "F2", "R6a", 3, [(17, 94), (8, 94), (8, 99)], style="engawa"),
        C("C11", "F2", "R6b", 3, [(25, 94), (34, 94), (34, 99)], style="engawa"),
        C("C12", "R6a", "R7", 3, [(8, 111), (8, 120), (16, 120)], style="torii"),
        C("C13", "R6b", "R7", 3, [(34, 112), (34, 120), (25, 120)], style="torii"),
        C("C14", "R7", "Boss", 3, [(21, 124), (21, 129)],
          alcoves=[(2, [(21, 126), (17, 126)], [("brazier_2", 17.5, 126.0, 0)]), (2, [(22, 126), (26, 126)], [("brazier_2", 25.5, 126.0, 0)])]),
    ]
    return dict(id="Yomi_A", rooms=rooms, corridors=corridors, seed=101)


def layout_b():
    """B: the westward pilgrim road. From a stair in the south-east, a torii road west to the first hall, a fork north
    (cedar hall) / south (the pond courtyard), the shrine garden, a ruined graveyard hall, east to the elite's bell
    court, a fork north (moss garden) / south (cedar hall) and a last engawa walk to the throne in the north-east."""
    rooms = [
        R("R0", "Start", 60, 4, 9, 10, style="garden", braziers=False,
          decor=[("entrance_0", 7.5, 5.0, 90), ("brazier_1", 6.0, 1.5, 0), ("brazier_1", 6.0, 8.5, 0), ("maple_0", 1.5, 8.5, 0),
                 ("jizo_0", 2.0, 0.6, 0)],
          spawns=[(3.5, 4.0), (3.5, 5.5), (5.0, 4.0), (5.0, 5.5)]),
        R("R1", "Combat", 40, 15, 15, 11, cut=[(0, 0, 3, 3), (12, 8, 3, 3)],
          pillars=[(4.5, 3.5, "pillar_0"), (10.5, 3.5, "pillar_0"), (4.5, 7.5, "pillar_0"), (10.5, 7.5, "pillar_0")],
          big=("floor_big_2x2", 7.5, 5.5), decor=[("statue_komainu", 7.5, 10.0, 180), ("taru_0", 13.5, 1.0, 0), ("urn_0", 0.6, 10.4, 0),
                                                  ("rubble_0", 13.5, 6.0, 0)]),
        R("F1", "Fork", 30, 17, 6, 7, braziers=False, decor=[("brazier_2", 0.8, 3.5, 0)]),
        R("R2a", "Combat", 26, 29, 14, 12, style="wood",
          pillars=[(x, y, "pillar_1") for x in (3.5, 10.5) for y in (3.5, 8.5)],
          decor=[("jizo_0", 7.0, 11.4, 180), ("taru_0", 12.8, 10.8, 0), ("urn_1", 0.6, 11.4, 0), ("bell_0", 13.0, 6.0, 90)]),
        R("R2b", "Combat", 10, 4, 13, 12, style="garden", pit=(6, 6),
          decor=[("maple_0", 1.8, 10.2, 0), ("maple_0", 11.2, 10.2, 0), ("brazier_0", 1.2, 1.2, 0), ("rock_shimenawa", 11.5, 1.8, 0)]),
        R("R3", "Choice", 12, 22, 8, 8, style="garden",
          decor=[("maple_0", 1.5, 6.5, 0), ("statue_komainu", 7.0, 6.5, 90), ("urn_0", 0.6, 0.6, 0)]),
        R("R4", "Combat", 8, 37, 14, 12, style="ruin", cut=[(0, 9, 3, 3)],
          pillars=[(4.0, 3.5, "pillar_2"), (10.0, 3.5, "pillar_0"), (10.0, 8.5, "pillar_2")],
          decor=[("grave_0", 6.0, 11.0, 0), ("grave_0", 12.5, 11.0, 0), ("rubble_1", 4.5, 7.5, 0), ("jizo_0", 1.5, 0.6, 0),
                 ("rubble_0", 12.5, 1.2, 0)]),
        R("R5", "Elite", 26, 48, 16, 13,
          pillars=[(4.5, 3.5, "pillar_0"), (11.5, 3.5, "pillar_0"), (4.5, 9.5, "pillar_0"), (11.5, 9.5, "pillar_0")],
          big=("floor_big_4x4", 8, 6.5), decor=[("bell_0", 8.0, 12.0, 180), ("maple_0", 1.5, 11.5, 0), ("maple_0", 14.5, 11.5, 0),
                                                ("brazier_2", 1.0, 6.5, 0), ("statue_komainu", 15.0, 2.5, 90)]),
        R("F2", "Fork", 46, 51, 7, 6, braziers=False, decor=[("brazier_2", 6.2, 3.0, 0)]),
        R("R6a", "Combat", 43, 63, 15, 11, style="garden",
          decor=[("maple_0", 2.0, 9.0, 0), ("maple_0", 13.0, 9.0, 0), ("rock_shimenawa", 7.5, 9.5, 0), ("brazier_0", 1.2, 1.2, 0),
                 ("brazier_0", 13.8, 1.2, 0)]),
        R("R6b", "Combat", 52, 37, 14, 11, style="wood",
          pillars=[(x, y, "pillar_1") for x in (3.5, 10.5) for y in (3.0, 8.0)],
          big=("floor_big_2x2", 7, 5.5), decor=[("taru_0", 13.0, 1.0, 0), ("jizo_0", 7.0, 10.4, 180), ("urn_0", 0.6, 0.6, 0)]),
        R("R7", "Choice", 62, 56, 8, 8, decor=[("statue_komainu", 7.0, 1.5, 90), ("urn_1", 7.4, 7.4, 0), ("brazier_2", 1.0, 7.0, 0)]),
        R("Boss", "Boss", 72, 64, 18, 18, pillars=[(4.5, 4.5, "pillar_1"), (13.5, 4.5, "pillar_1"), (4.5, 10.5, "pillar_1"), (13.5, 10.5, "pillar_1")],
          decor=[("boss_dais", 9.0, 14.0, 180), ("brazier_1", 1.5, 1.5, 0), ("brazier_1", 16.5, 1.5, 0), ("brazier_2", 1.5, 16.5, 0),
                 ("brazier_2", 16.5, 16.5, 0), ("statue_komainu", 3.0, 14.0, 180), ("statue_komainu", 15.0, 14.0, 180),
                 ("rock_shimenawa", 1.5, 8.0, 0), ("bell_0", 16.8, 8.0, 90)],
          big=[("floor_big_4x4", 9, 8), ("floor_big_2x2", 9, 3)], braziers=False, nmobs=10),
    ]
    corridors = [
        C("C1", "R0", "R1", 3, [(59, 9), (50, 9), (50, 14)], style="torii"),
        C("C2", "R1", "F1", 3, [(39, 20), (36, 20)]),
        C("C3", "F1", "R2a", 3, [(32, 24), (32, 28)]),
        C("C4", "F1", "R2b", 3, [(32, 16), (32, 10), (23, 10)], style="torii"),
        C("C5", "R2b", "R3", 3, [(16, 16), (16, 21)], style="engawa"),
        C("C6", "R2a", "R3", 3, [(25, 35), (23, 35), (23, 26), (20, 26)], style="engawa"),
        C("C7", "R3", "R4", 3, [(15, 30), (15, 36)], style="engawa"),
        C("C8", "R4", "R5", 3, [(22, 43), (30, 43), (30, 47)], style="torii"),
        C("C9", "R5", "F2", 3, [(42, 54), (45, 54)]),
        C("C10", "F2", "R6a", 3, [(49, 57), (49, 62)]),
        C("C11", "F2", "R6b", 3, [(49, 50), (49, 42), (51, 42)]),
        C("C12", "R6a", "R7", 3, [(58, 68), (66, 68), (66, 64)], style="engawa"),
        C("C13", "R6b", "R7", 3, [(63, 48), (63, 55)], style="engawa"),
        C("C14", "R7", "Boss", 3, [(70, 60), (80, 60), (80, 63)], style="torii"),
    ]
    return dict(id="Yomi_B", rooms=rooms, corridors=corridors, seed=211)


def layout_c():
    """C: the eastern switchback. West stair, a pillared hall, a fork west (cedar hall) / east (the pond courtyard)
    meeting at a shrine garden, north to a ruined hall and the elite's chrysanthemum court, a fork north (moss
    garden) / south (graveyard hall) round to the shrine in the east and up a torii road to the throne."""
    rooms = [
        R("R0", "Start", 2, 30, 9, 9, style="garden", braziers=False,
          decor=[("entrance_0", 1.5, 4.5, -90), ("brazier_1", 3.5, 1.2, 0), ("brazier_1", 3.5, 7.8, 0), ("maple_0", 7.5, 7.5, 0),
                 ("statue_komainu", 8.0, 1.5, 90)],
          spawns=[(5.0, 3.5), (5.0, 5.0), (6.5, 3.5), (6.5, 5.0)]),
        R("R1", "Combat", 17, 28, 15, 13, cut=[(0, 0, 3, 3), (12, 0, 3, 3)],
          pillars=[(x, y, "pillar_0") for x in (4.5, 10.5) for y in (4.0, 9.5)],
          big=("floor_big_4x4", 7.5, 6.5), decor=[("statue_komainu", 1.0, 10.5, -90), ("taru_0", 13.5, 11.5, 0), ("rubble_0", 13.0, 4.0, 0)]),
        R("F1", "Fork", 21, 45, 7, 6, braziers=False, decor=[("rock_shimenawa", 3.5, 4.4, 0)]),
        R("R2a", "Combat", 4, 53, 14, 12, style="wood", cut=[(11, 9, 3, 3)],
          pillars=[(3.5, 3.5, "pillar_1"), (10.5, 3.5, "pillar_1"), (3.5, 8.5, "pillar_1")],
          decor=[("jizo_0", 7.0, 11.4, 180), ("taru_0", 1.2, 11.0, 0), ("bell_0", 12.8, 6.0, 90), ("urn_0", 0.6, 0.6, 0)]),
        R("R2b", "Combat", 32, 53, 14, 13, style="garden", pit=(7, 6),
          decor=[("maple_0", 2.0, 11.0, 0), ("maple_0", 12.0, 11.0, 0), ("brazier_0", 12.6, 1.2, 0), ("rock_shimenawa", 1.8, 1.8, 0)]),
        R("R3", "Choice", 21, 70, 8, 8, style="garden",
          decor=[("maple_0", 1.5, 6.5, 0), ("maple_0", 6.5, 6.5, 0), ("urn_1", 0.6, 0.6, 0)]),
        R("R4", "Combat", 18, 83, 15, 12, style="ruin",
          pillars=[(4.0, 3.5, "pillar_2"), (11.0, 3.5, "pillar_0"), (4.0, 8.5, "pillar_0"), (11.0, 8.5, "pillar_2")],
          decor=[("rubble_1", 1.5, 6.0, 90), ("grave_0", 2.0, 11.0, 0), ("jizo_0", 12.0, 11.4, 180), ("rubble_0", 1.5, 1.2, 0)]),
        R("R5", "Elite", 43, 82, 16, 13,
          pillars=[(4.5, 3.5, "pillar_0"), (11.5, 3.5, "pillar_0"), (4.5, 9.5, "pillar_0"), (11.5, 9.5, "pillar_0")],
          big=("floor_big_4x4", 8, 6.5), decor=[("statue_komainu", 6.0, 12.0, 180), ("statue_komainu", 10.0, 12.0, 180),
                                                ("brazier_2", 1.0, 1.0, 0), ("brazier_2", 15.0, 1.0, 0), ("maple_0", 1.5, 11.5, 0), ("maple_0", 14.5, 11.5, 0)]),
        R("F2", "Fork", 63, 85, 6, 7, braziers=False, decor=[("brazier_2", 5.2, 3.5, 0)]),
        R("R6a", "Combat", 59, 98, 15, 11, style="garden",
          decor=[("maple_0", 2.0, 9.0, 0), ("rock_shimenawa", 13.0, 9.0, 0), ("brazier_0", 7.5, 9.8, 0), ("brazier_0", 1.2, 1.2, 0),
                 ("urn_1", 14.4, 0.6, 0)]),
        R("R6b", "Combat", 60, 66, 14, 12, style="ruin",
          pillars=[(3.5, 3.5, "pillar_2"), (10.5, 3.5, "pillar_0"), (3.5, 8.5, "pillar_0")],
          decor=[("grave_0", 11.5, 10.8, 0), ("grave_0", 2.0, 1.4, 180), ("jizo_0", 7.0, 0.6, 0), ("rubble_0", 12.5, 1.5, 0)]),
        R("R7", "Choice", 80, 86, 8, 8, decor=[("statue_komainu", 1.0, 1.5, -90), ("urn_0", 7.4, 0.6, 0), ("brazier_2", 7.0, 7.0, 0)]),
        R("Boss", "Boss", 90, 96, 18, 18, pillars=[(3.5, 4.5, "pillar_0"), (14.5, 4.5, "pillar_0"), (3.5, 10.5, "pillar_0"), (14.5, 10.5, "pillar_0")],
          decor=[("boss_dais", 9.0, 14.0, 180), ("brazier_1", 1.5, 1.5, 0), ("brazier_1", 16.5, 1.5, 0), ("brazier_2", 1.5, 16.5, 0),
                 ("brazier_2", 16.5, 16.5, 0), ("maple_0", 2.0, 8.0, 0), ("maple_0", 16.0, 8.0, 0), ("jizo_0", 5.0, 0.6, 0)],
          big=[("floor_big_4x4", 9, 8), ("floor_big_2x2", 9, 3)], braziers=False, nmobs=10),
    ]
    corridors = [
        C("C1", "R0", "R1", 3, [(11, 34), (16, 34)], style="engawa"),
        C("C2", "R1", "F1", 3, [(24, 41), (24, 44)]),
        C("C3", "F1", "R2a", 3, [(20, 48), (12, 48), (12, 52)], style="torii"),
        C("C4", "F1", "R2b", 3, [(28, 48), (38, 48), (38, 52)], style="engawa"),
        C("C5", "R2a", "R3", 3, [(8, 65), (8, 74), (20, 74)], style="torii"),
        C("C6", "R2b", "R3", 3, [(38, 66), (38, 74), (29, 74)], style="torii"),
        C("C7", "R3", "R4", 3, [(25, 78), (25, 82)]),
        C("C8", "R4", "R5", 3, [(33, 88), (42, 88)], style="engawa"),
        C("C9", "R5", "F2", 3, [(59, 88), (62, 88)]),
        C("C10", "F2", "R6a", 3, [(66, 92), (66, 97)]),
        C("C11", "F2", "R6b", 3, [(66, 84), (66, 78)]),
        C("C12", "R6a", "R7", 3, [(74, 103), (83, 103), (83, 94)], style="torii"),
        C("C13", "R6b", "R7", 3, [(74, 72), (83, 72), (83, 85)], style="torii"),
        C("C14", "R7", "Boss", 3, [(88, 89), (98, 89), (98, 95)], style="engawa"),
    ]
    return dict(id="Yomi_C", rooms=rooms, corridors=corridors, seed=307)


LAYOUTS = [layout_a, layout_b, layout_c]


# ====================================================================== Yomi dressing over the shared assembler
class Plan(NL.Plan):
    def build(self):
        super().build()
        return self

    # floors per room / corridor style
    def floor_tiles(self):
        covered = set()
        rnd = self.rnd
        for r in self.spec["rooms"]:
            x0, y0, w, h = r["rect"]
            if r["pit"]:
                px, py = r["pit"]
                cells = {(x0 + px - 2 + a, y0 + py - 2 + b) for a in range(4) for b in range(4)}
                self.pit |= cells
                covered |= cells
                self.place("pit_4x4", m(x0 + px), m(y0 + py), 0.0, 0.0)
                self.blocked |= cells
            bigs = r["big"] if isinstance(r["big"], list) else ([r["big"]] if r["big"] else [])
            for (pid, bx, by) in bigs:
                n = self.meta[pid]["cells"][0]
                cells = {(int(round(x0 + bx - n / 2)) + a, int(round(y0 + by - n / 2)) + b) for a in range(n) for b in range(n)}
                if cells <= self.area_cells[r["id"]] and not (cells & covered):
                    covered |= cells
                    self.pieces.append((pid, m(x0 + bx), m(y0 + by), 0.0, 0.0, 1.0))
                else:
                    self.warn.append(f"big tile {pid} does not fit in {r['id']}")
        F = self.floor
        for c in sorted(F):
            if c in covered:
                continue
            o = self.owner.get(c, "")
            rs = self.roomspec.get(o)
            cs = self.corr_style.get(o)
            if rs is not None:
                st = rs["style"]
                edge = any((c[0] + a, c[1] + b) not in F for a in (-1, 0, 1) for b in (-1, 0, 1)) or c in self.door_cells
                if st == "garden":
                    if edge:
                        pid = "floor_wood"
                    else:
                        pid = rnd.choices(("floor_gravel", "floor_moss"), (80, 20))[0]
                elif st == "wood":
                    pid = "floor_wood" if not edge or rnd.random() < 0.8 else "floor_0"
                elif st == "ruin":
                    pid = rnd.choices(("floor_0", "floor_1", "floor_2", "floor_3"), (37, 25, 36, 2))[0]
                else:
                    pid = rnd.choices(("floor_0", "floor_1", "floor_2", "floor_3"), (56, 30, 12, 2))[0]
            elif c in self.door_cells:
                pid = "floor_0"
            elif cs == "engawa":
                pid = "floor_wood"
            else:
                pid = rnd.choices(("floor_1", "floor_0", "floor_2"), (55, 30, 15))[0]
            yaw = rnd.choice((0, 180)) if pid == "floor_gravel" else rnd.choice((0, 90, 180, 270))
            if pid == "floor_wood":
                yaw = rnd.choice((0, 180))
                # boards run along the walk: across a corridor's straight / along a room edge
                if cs == "engawa" and self.corr_axis.get(c) == "y":
                    yaw = 90.0
            self.pieces.append((pid, m(c[0] + 0.5), m(c[1] + 0.5), 0.0, yaw, 1.0))

    def find_doors(self):
        super().find_doors()
        self.corr_style = {c["id"]: c.get("style", "stone") for c in self.spec["corridors"]}
        self.corr_axis = {}
        for c in self.spec["corridors"]:
            for (a, b) in zip(c["pts"], c["pts"][1:]):
                ax = "y" if a[0] == b[0] else "x"
                i0, i1 = sorted((a[0], b[0]))
                j0, j1 = sorted((a[1], b[1]))
                for i in range(i0 - 1, i1 + 2):
                    for j in range(j0 - 1, j1 + 2):
                        self.corr_axis.setdefault((i, j), ax)

    # torii runs, lanterns, leaves
    def torii_runs(self):
        F = self.floor
        for c in self.spec["corridors"]:
            if c.get("style") != "torii" or c["w"] != 3:
                continue
            for (a, b) in zip(c["pts"], c["pts"][1:]):
                if a[0] == b[0]:
                    d, n, yaw = (0, 1 if b[1] > a[1] else -1), abs(b[1] - a[1]), 0.0
                else:
                    d, n, yaw = (1 if b[0] > a[0] else -1, 0), abs(b[0] - a[0]), 90.0
                for k in range(2, n - 1, 3):
                    ci = (a[0] + d[0] * k, a[1] + d[1] * k)
                    side = [(ci[0] + d[1] * s, ci[1] + d[0] * s) for s in (-2, 2)]
                    if any(sc in F for sc in side) or self.near_door(ci, 2):
                        continue
                    self.place("torii_0", m(ci[0] + 0.5), m(ci[1] + 0.5), 0.0, yaw, block=False)

    def decor_auto(self):
        self.torii_runs()
        F = self.floor
        rnd = self.rnd
        # wall lanterns on single-faced tall walls
        for (i, j), info in sorted(self.wall_info.items()):
            if not (isinstance(info, tuple) and info[0] == "tall1"):
                continue
            s = info[1]
            di, dj = N4[s]
            fc = (i + di, j + dj)
            o = self.owner.get(fc, "")
            if fc in self.door_cells or self.near_door(fc, 1) or fc in self.blocked:
                continue
            step = 3 if o.startswith("C") else 4
            if (i + j) % step != 0:
                continue
            x, y = m(i + 0.5) + di * 1.5, m(j + 0.5) + dj * 1.5
            self.place("torch_0", x, y, 0.0, TALL_FACE[s], block=False)
        # room corner stone lanterns (every third room burns blue onibi)
        for k, r in enumerate(self.spec["rooms"]):
            if not r["braziers"]:
                continue
            cells = self.area_cells[r["id"]]
            x0, y0, w, h = r["rect"]
            pid = "brazier_2" if k % 3 == 2 else "brazier_0"
            for (cx, cy) in ((x0 + 1, y0 + 1), (x0 + w - 2, y0 + 1), (x0 + 1, y0 + h - 2), (x0 + w - 2, y0 + h - 2)):
                c = (cx, cy)
                if c in cells and c not in self.blocked and not self.near_door(c, 1):
                    self.place(pid, m(cx + 0.5), m(cy + 0.5), 0.0, 0.0)
        # leaf drifts against walls, litter, scatter props
        for c in sorted(F):
            if c in self.blocked or c in self.door_cells or c in self.pit or self.near_door(c, 1):
                continue
            o = self.owner.get(c, "")
            rs = self.roomspec.get(o)
            walls = [s for s, (di, dj) in N4.items() if (c[0] + di, c[1] + dj) not in F]
            x, y = m(c[0] + 0.5), m(c[1] + 0.5)
            st = rs["style"] if rs else ("corridor_" + self.corr_style.get(o, "stone"))
            p_drift = 0.22 if st in ("ruin", "garden") else (0.16 if o.startswith("C") else 0.08)
            if walls and rnd.random() < p_drift:
                s = rnd.choice(walls)
                yaw = {"N": 180.0, "S": 0.0, "E": 90.0, "W": -90.0}[s]
                self.pieces.append(("leaves_2", x, y, 0.0, yaw % 360, 1.0))
            elif not walls and rnd.random() < (0.07 if st in ("ruin", "garden", "wood") else 0.03):
                self.pieces.append(("leaves_0", x, y, 0.0, rnd.choice((0, 90, 180, 270)), 1.0))
            elif not walls and st == "garden" and rnd.random() < 0.06:
                self.pieces.append(("stones_0", x, y, 0.0, rnd.choice((0, 90, 180, 270)), 1.0))
            elif walls and o.startswith("R") and rnd.random() < 0.05:
                s = walls[0]
                di, dj = N4[s]
                pid = rnd.choice(("urn_0", "urn_1", "rubble_0") if st != "ruin" else ("rubble_0", "rubble_0", "urn_0"))
                self.place(pid, x + di * 0.7, y + dj * 0.7, 0.0, rnd.uniform(0, 360) // 15 * 15)


def assemble(spec, meta):
    return Plan(spec, meta).build()
