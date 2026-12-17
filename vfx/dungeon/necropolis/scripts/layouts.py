"""Necropolis layouts: hand-placed rooms and corridors on the 3 m cell grid, and the assembler that turns them into
kit placements + the semantic layer of the Blender -> Roblox layout contract (roblox/TRIALS.md, "Layout format").

Pure Python. build.py turns `assemble(spec)` into Blender objects (pieces as linked duplicates, collision / floor
boxes, room / gate empties, nav mesh, lights, markers); the exporter reads them back from the .blend, so hand edits
made in Blender after a build are what ships.

Authoring units: CELLS. Room rect = (x0, y0, w, h) interior cells (x right, y = north = Roblox -Z). Corridor points
are centreline cells (width 3: offsets -1..1, width 2: -1..0). Decor positions are pivots in cell units from the
room's (x0, y0) corner (cell centre = +0.5), yaw in degrees (pieces face +Y at yaw 0; 180 faces south / the camera).
"""
import math
import random

from necro_common import CELL

TALL_FACE = {"S": 180.0, "E": -90.0, "W": 90.0}
WALL_STYLES = [("wall_0", 46), ("wall_1", 26), ("wall_2", 16), ("wall_3", 12)]
N4 = {"N": (0, 1), "E": (1, 0), "S": (0, -1), "W": (-1, 0)}
WALL_H = 4.0            # collision height, metres (12 studs)
ROOM_H = 4.0


def R(id, kind, x0, y0, w, h, **kw):
    d = dict(id=id, kind=kind, rect=(x0, y0, w, h), cut=[], pillars=[], pit=None, decor=[], big=None, braziers=True,
             next=[], nmobs=None, reward=None, spawns=None)
    d.update(kw)
    return d


def C(id, frm, to, w, pts, alcoves=(), decor=()):
    return dict(id=id, kind="Corridor", frm=frm, to=to, w=w, pts=pts, alcoves=list(alcoves), decor=list(decor))


# ====================================================================== the layouts
def layout_a():
    """A: the long descent north. Start -> R1 cross -> fork (west pillared hall | east burial pit) -> shrine room ->
    L-hall -> elite sphinx gallery -> fork (west long gallery | east cross) -> choice -> boss hall."""
    rooms = [
        R("R0", "Start", 30, 2, 10, 8, decor=[("entrance_0", 8.5, 4.0, 90), ("brazier_1", 9.0, 0.8, 0), ("brazier_1", 9.0, 7.2, 0),
                                               ("obelisk_0", 2.5, 7.3, 0), ("obelisk_0", 7.5, 7.3, 0), ("urn_0", 0.6, 7.4, 0),
                                               ("statue_jackal", 0.9, 3.5, -90), ("urn_1", 0.6, 0.6, 0)],
          braziers=False, spawns=[(5.0, 3.5), (5.0, 5.0), (3.5, 3.5), (3.5, 5.0)]),
        R("R1", "Combat", 38, 18, 14, 12, cut=[(0, 0, 3, 3), (11, 0, 3, 3), (0, 9, 3, 3), (11, 9, 3, 3)],
          pillars=[(3.5, 3.5, "pillar_0"), (10.5, 3.5, "pillar_0"), (3.5, 8.5, "pillar_0"), (10.5, 8.5, "pillar_0")],
          big=("floor_big_4x4", 7, 6), decor=[("statue_jackal", 1.5, 6.0, -90), ("statue_jackal", 12.5, 6.0, 90),
                                              ("urn_0", 3.6, 11.4, 0), ("rubble_0", 9.5, 1.5, 30)]),
        R("F1", "Fork", 41, 35, 7, 6, decor=[("obelisk_0", 3.5, 5.3, 0), ("urn_1", 0.6, 5.4, 0), ("urn_1", 6.4, 5.4, 0)], braziers=False),
        R("R2a", "Combat", 12, 40, 13, 11,
          pillars=[(x, y, "pillar_1") for x in (3.5, 9.5) for y in (2.5, 8.5)] + [(1.5, 5.5, "pillar_2")],
          big=("floor_big_2x2", 6.5, 5.5), decor=[("sarcophagus_1", 11.0, 9.0, 90), ("urn_0", 12.4, 10.4, 0), ("rubble_0", 1.5, 1.5, 0)]),
        R("R2b", "Combat", 62, 40, 12, 12, pit=(6, 6), decor=[("statue_jackal", 1.0, 1.4, 45), ("statue_jackal", 11.0, 1.4, -45),
                                                               ("urn_1", 0.6, 11.4, 0), ("urn_0", 11.4, 11.3, 0)]),
        R("R3", "Choice", 40, 58, 8, 8, decor=[("statue_sphinx", 1.0, 6.0, -90), ("statue_sphinx", 7.0, 6.0, 90), ("urn_0", 0.6, 0.6, 0),
                                                ("urn_0", 7.4, 0.6, 0)], braziers=True),
        R("R4", "Combat", 34, 71, 15, 12, cut=[(9, 7, 6, 5)],
          pillars=[(3.5, 3.5, "pillar_2"), (10.5, 3.5, "pillar_0"), (3.5, 8.5, "pillar_0")],
          big=("floor_big_2x2", 6, 5), decor=[("sarcophagus_0", 13.0, 3.5, 0), ("rubble_1", 7.5, 9.5, 0), ("rubble_0", 12.5, 1.0, 0),
                                               ("sarcophagus_1", 1.0, 6.0, 0), ("urn_1", 8.4, 11.4, 0)]),
        R("R5", "Elite", 30, 92, 16, 13,
          decor=[("statue_sphinx", 1.0, 4.0, -90), ("statue_sphinx", 1.0, 9.5, -90), ("statue_sphinx", 15.0, 4.0, 90),
                 ("statue_sphinx", 15.0, 9.5, 90), ("obelisk_0", 4.5, 11.5, 0), ("obelisk_0", 11.5, 11.5, 0)],
          pillars=[(4.5, 3.5, "pillar_0"), (11.5, 3.5, "pillar_0"), (4.5, 8.5, "pillar_0"), (11.5, 8.5, "pillar_0")],
          big=("floor_big_4x4", 8, 6)),
        R("F2", "Fork", 35, 109, 7, 6, decor=[("statue_jackal", 3.5, 5.0, 180), ("urn_0", 0.6, 5.4, 0), ("urn_0", 6.4, 5.4, 0)], braziers=False),
        R("R6a", "Combat", 4, 113, 17, 9,
          pillars=[(x, y, "pillar_0") for x in (2.5, 6.5, 10.5, 14.5) for y in (1.5, 7.5)],
          decor=[("sarcophagus_0", 4.5, 7.6, 90), ("sarcophagus_0", 12.5, 7.6, 90), ("urn_1", 0.6, 4.5, 0), ("rubble_0", 8.5, 1.3, 0)],
          big=("floor_big_2x2", 8, 4.5)),
        R("R6b", "Combat", 56, 112, 12, 12, cut=[(0, 0, 3, 3), (9, 0, 3, 3), (0, 9, 3, 3), (9, 9, 3, 3)],
          pillars=[(3.5, 3.5, "pillar_1"), (8.5, 3.5, "pillar_1"), (3.5, 8.5, "pillar_1"), (8.5, 8.5, "pillar_1")],
          big=("floor_big_4x4", 6, 6), decor=[("obelisk_0", 3.6, 10.5, 0), ("obelisk_0", 8.4, 10.5, 0)]),
        R("R7", "Choice", 34, 134, 9, 8, decor=[("statue_jackal", 1.0, 6.5, -90), ("statue_jackal", 8.0, 6.5, 90), ("urn_1", 0.6, 0.6, 0),
                                                 ("urn_0", 8.4, 0.6, 0)]),
        R("Boss", "Boss", 29, 150, 18, 18, pillars=[(3.5, 4.5, "pillar_0"), (14.5, 4.5, "pillar_0"), (3.5, 10.5, "pillar_0"), (14.5, 10.5, "pillar_0")],
          decor=[("boss_dais", 9.0, 14.0, 180), ("statue_jackal", 5.0, 14.5, 180), ("statue_jackal", 13.0, 14.5, 180),
                 ("brazier_1", 1.5, 1.5, 0), ("brazier_1", 16.5, 1.5, 0), ("brazier_1", 1.5, 16.5, 0), ("brazier_1", 16.5, 16.5, 0),
                 ("obelisk_0", 1.0, 8.0, 0), ("obelisk_0", 17.0, 8.0, 0), ("sarcophagus_1", 1.2, 12.5, 0), ("rubble_0", 16.0, 12.0, 0)],
          big=[("floor_big_4x4", 9, 8), ("floor_big_2x2", 4, 8), ("floor_big_2x2", 14, 8), ("floor_big_2x2", 9, 3)],
          braziers=False, nmobs=10),
    ]
    corridors = [
        C("C1", "R0", "R1", 3, [(35, 10), (35, 14), (45, 14), (45, 17)],
          alcoves=[(3, [(35, 14), (31, 14)], [("statue_jackal", 31.5, 14.5, -90)])]),
        C("C2", "R1", "F1", 3, [(45, 30), (45, 32), (43, 32), (43, 34)]),
        C("C3", "F1", "R2a", 3, [(40, 38), (29, 38), (29, 45), (25, 45)],
          alcoves=[(2, [(29, 38), (29, 33)], [("sarcophagus_1", 28.0, 33.6, 0)])]),
        C("C4", "F1", "R2b", 3, [(48, 38), (58, 38), (58, 43), (61, 43)],
          alcoves=[(2, [(58, 38), (58, 33)], [("obelisk_0", 57.0, 33.5, 0)])]),
        C("C5", "R2a", "R3", 3, [(18, 51), (18, 56), (30, 56), (30, 61), (39, 61)],
          alcoves=[(2, [(18, 56), (13, 56)], [("statue_sphinx", 13.0, 55.0, 90)])]),
        C("C6", "R2b", "R3", 3, [(68, 52), (68, 61), (48, 61)],
          alcoves=[(2, [(68, 57), (73, 57)], [("sarcophagus_0", 72.5, 56.0, 90)])]),
        C("C7", "R3", "R4", 3, [(44, 66), (44, 68), (40, 68), (40, 70)]),
        C("C8", "R4", "R5", 3, [(38, 83), (38, 86), (42, 86), (42, 91)]),
        C("C9", "R5", "F2", 3, [(38, 105), (38, 108)]),
        C("C10", "F2", "R6a", 3, [(34, 112), (27, 112), (27, 117), (21, 117)]),
        C("C11", "F2", "R6b", 3, [(42, 112), (50, 112), (50, 117), (55, 117)]),
        C("C12", "R6a", "R7", 3, [(12, 122), (12, 127), (28, 127), (28, 137), (33, 137)],
          alcoves=[(2, [(12, 127), (7, 127)], [("obelisk_0", 7.0, 127.0, 0)])]),
        C("C13", "R6b", "R7", 3, [(62, 124), (62, 129), (48, 129), (48, 137), (43, 137)],
          alcoves=[(2, [(62, 129), (67, 129)], [("statue_jackal", 67.0, 128.5, 90)])]),
        C("C14", "R7", "Boss", 3, [(38, 142), (38, 149)],
          alcoves=[(2, [(38, 145), (34, 145)], [("brazier_0", 34.5, 145.0, 0)]), (2, [(39, 145), (43, 145)], [("brazier_0", 42.5, 145.0, 0)])]),
    ]
    return dict(id="Necropolis_A", rooms=rooms, corridors=corridors, seed=11)


def layout_b():
    """B: the eastward tomb road. A switchback descent: start west, two long legs east and back, boss in the
    north-east. Fork 1 splits north/south around a shared spine, fork 2 splits around the elite's flanks."""
    rooms = [
        R("R0", "Start", 2, 40, 9, 10, decor=[("entrance_0", 1.5, 5.0, -90), ("brazier_1", 2.0, 2.5, 0), ("brazier_1", 7.0, 2.5, 0),
                                              ("obelisk_0", 1.5, 8.5, 0), ("urn_0", 7.4, 9.4, 0)],
          braziers=False, spawns=[(3.5, 6.0), (5.5, 6.0), (3.5, 7.5), (5.5, 7.5)]),
        R("R1", "Combat", 18, 36, 14, 14, cut=[(0, 0, 4, 4), (10, 10, 4, 4)],
          pillars=[(5.5, 5.5, "pillar_0"), (8.5, 8.5, "pillar_0"), (5.5, 8.5, "pillar_2"), (8.5, 5.5, "pillar_0")],
          decor=[("sarcophagus_1", 1.5, 10.0, 0), ("urn_1", 13.4, 0.6, 0), ("rubble_0", 12.0, 2.0, 0), ("statue_jackal", 2.0, 12.5, -90)]),
        R("F1", "Fork", 39, 40, 6, 7, decor=[("obelisk_0", 4.8, 3.5, 0)], braziers=False),
        R("R2a", "Combat", 50, 54, 15, 11, pillars=[(x, y, "pillar_1") for x in (3.5, 11.5) for y in (2.5, 8.5)],
          decor=[("statue_sphinx", 7.5, 9.0, 180), ("urn_0", 0.6, 10.4, 0), ("urn_0", 14.4, 10.4, 0), ("rubble_0", 1.5, 1.5, 0)]),
        R("R2b", "Combat", 50, 24, 14, 12, pit=(7, 6), decor=[("obelisk_0", 1.5, 10.5, 0), ("obelisk_0", 12.5, 10.5, 0),
                                                               ("urn_1", 0.6, 0.6, 0), ("urn_1", 13.4, 0.6, 0)]),
        R("R3", "Choice", 72, 41, 8, 8, decor=[("statue_jackal", 1.0, 6.5, -90), ("statue_jackal", 7.0, 6.5, 90), ("urn_0", 0.6, 0.6, 0)]),
        R("R4", "Combat", 86, 38, 16, 14, cut=[(0, 10, 5, 4), (11, 10, 5, 4)],
          pillars=[(4.5, 4.5, "pillar_0"), (11.5, 4.5, "pillar_0"), (4.5, 8.5, "pillar_1"), (11.5, 8.5, "pillar_1")],
          big=("floor_big_4x4", 8, 5), decor=[("sarcophagus_0", 2.0, 8.5, 0), ("sarcophagus_0", 14.0, 8.5, 0), ("urn_0", 0.6, 0.6, 0), ("rubble_1", 13.0, 1.3, 0)]),
        R("R5", "Elite", 84, 62, 16, 14, cut=[(0, 0, 3, 3), (13, 0, 3, 3), (0, 11, 3, 3), (13, 11, 3, 3)],
          pillars=[(4.5, 4.5, "pillar_0"), (11.5, 4.5, "pillar_0"), (4.5, 9.5, "pillar_0"), (11.5, 9.5, "pillar_0")],
          big=("floor_big_4x4", 8, 7), decor=[("statue_sphinx", 1.0, 10.0, -90), ("statue_sphinx", 15.0, 10.0, 90),
                                              ("obelisk_0", 8.0, 12.5, 0)]),
        R("F2", "Fork", 67, 66, 7, 7, decor=[("statue_jackal", 3.5, 0.9, 0)], braziers=False),
        R("R6a", "Combat", 46, 81, 16, 10, pillars=[(x, y, "pillar_0") for x in (3.5, 8.0, 12.5) for y in (2.0, 8.0)],
          decor=[("sarcophagus_0", 5.75, 8.0, 90), ("sarcophagus_0", 10.25, 8.0, 90), ("urn_1", 15.4, 0.6, 0)], big=("floor_big_2x2", 8, 5)),
        R("R6b", "Combat", 44, 67, 14, 10, cut=[(10, 0, 4, 4)],
          pillars=[(3.5, 3.5, "pillar_2"), (3.5, 7.5, "pillar_0"), (7.5, 7.5, "pillar_0")],
          decor=[("rubble_1", 6.0, 1.5, 0), ("urn_0", 0.6, 10.4, 0), ("statue_jackal", 12.0, 9.0, 90)]),
        R("R7", "Choice", 30, 72, 8, 8, decor=[("statue_sphinx", 1.0, 4.5, -90), ("urn_0", 7.4, 7.4, 0)]),
        R("Boss", "Boss", 26, 92, 18, 18, pillars=[(4.5, 4.5, "pillar_1"), (13.5, 4.5, "pillar_1"), (4.5, 10.5, "pillar_1"), (13.5, 10.5, "pillar_1")],
          decor=[("boss_dais", 9.0, 14.0, 180), ("statue_sphinx", 3.0, 14.0, 180), ("statue_sphinx", 15.0, 14.0, 180),
                 ("brazier_1", 1.5, 1.5, 0), ("brazier_1", 16.5, 1.5, 0), ("brazier_1", 6.0, 16.5, 0), ("brazier_1", 12.0, 16.5, 0)],
          big=[("floor_big_4x4", 9, 8), ("floor_big_2x2", 4, 8), ("floor_big_2x2", 14, 8), ("floor_big_2x2", 9, 3)],
          braziers=False, nmobs=10),
    ]
    corridors = [
        C("C1", "R0", "R1", 3, [(11, 45), (14, 45), (14, 43), (17, 43)],
          alcoves=[(2, [(14, 45), (14, 49)], [("urn_1", 13.5, 48.6, 0)])]),
        C("C2", "R1", "F1", 3, [(32, 43), (38, 43)],
          alcoves=[(2, [(35, 43), (35, 38)], [("statue_jackal", 34.5, 38.6, 0)])]),
        C("C3", "F1", "R2a", 3, [(42, 47), (42, 59), (49, 59)]),
        C("C4", "F1", "R2b", 3, [(42, 39), (42, 30), (49, 30)],
          alcoves=[(2, [(42, 33), (37, 33)], [("sarcophagus_1", 37.5, 32.5, 90)])]),
        C("C5", "R2a", "R3", 3, [(65, 59), (68, 59), (68, 45), (71, 45)]),
        C("C6", "R2b", "R3", 3, [(64, 30), (76, 30), (76, 40)],
          alcoves=[(2, [(76, 30), (81, 30)], [("obelisk_0", 80.5, 29.5, 0)])]),
        C("C7", "R3", "R4", 3, [(80, 45), (85, 45)]),
        C("C8", "R4", "R5", 3, [(94, 52), (94, 56), (92, 56), (92, 61)]),
        C("C9", "R5", "F2", 3, [(83, 69), (74, 69)]),
        C("C10", "F2", "R6a", 3, [(70, 73), (70, 86), (62, 86)],
          alcoves=[(2, [(70, 79), (75, 79)], [("statue_jackal", 74.5, 78.5, 90)])]),
        C("C11", "F2", "R6b", 3, [(66, 69), (63, 69), (63, 73), (58, 73)],
          alcoves=[(2, [(63, 69), (63, 67)], [("urn_1", 62.5, 66.6, 0)])]),
        C("C12", "R6a", "R7", 3, [(45, 86), (41, 86), (41, 78), (38, 78)]),
        C("C13", "R6b", "R7", 3, [(43, 74), (38, 74)]),
        C("C14", "R7", "Boss", 3, [(34, 80), (34, 84), (36, 84), (36, 91)],
          alcoves=[(2, [(34, 84), (29, 84)], [("brazier_0", 29.5, 84.0, 0)])]),
    ]
    return dict(id="Necropolis_B", rooms=rooms, corridors=corridors, seed=23)


def layout_c():
    """C: the sunken ring. The boss tomb sits in the middle of the map and the run circles it: up the east side
    (fork: inner hall | outer burial pit), across the north (elite), down the west side (fork: outer hall | inner
    pillared hall), and only the last, longest corridor turns in to the tomb's south gate."""
    rooms = [
        R("R0", "Start", 36, 2, 10, 8, decor=[("entrance_0", 1.5, 4.0, -90), ("brazier_1", 1.5, 1.5, 0), ("brazier_1", 8.5, 1.5, 0),
                                               ("obelisk_0", 1.5, 6.5, 0), ("obelisk_0", 8.5, 6.5, 0)],
          braziers=False, spawns=[(4.0, 5.0), (6.0, 5.0), (4.0, 6.5), (6.0, 6.5)]),
        R("R1", "Combat", 34, 15, 14, 12, pillars=[(x, y, "pillar_0") for x in (3.5, 10.5) for y in (2.5, 9.5)],
          big=("floor_big_4x4", 7, 6), decor=[("sarcophagus_1", 1.0, 6.0, 0), ("urn_0", 13.4, 11.4, 0), ("rubble_0", 12.0, 1.5, 0),
                                              ("statue_jackal", 7.0, 11.0, 180)]),
        R("F1", "Fork", 54, 18, 6, 7, decor=[("obelisk_0", 1.0, 1.0, 0), ("urn_1", 5.4, 0.6, 0)], braziers=False),
        R("R2a", "Combat", 51, 34, 13, 12, cut=[(0, 8, 4, 4)], pillars=[(6.5, 4.0, "pillar_1"), (9.5, 8.5, "pillar_0")],
          decor=[("sarcophagus_0", 11.0, 2.5, 0), ("urn_1", 12.4, 6.0, 0), ("rubble_0", 1.5, 1.5, 0), ("statue_jackal", 11.0, 11.0, 180)]),
        R("R2b", "Combat", 66, 29, 14, 14, pit=(7, 7), decor=[("statue_jackal", 1.0, 1.4, 45), ("statue_jackal", 13.0, 1.4, -45),
                                                               ("urn_0", 0.6, 13.4, 0), ("urn_1", 13.4, 13.4, 0)]),
        R("R3", "Choice", 60, 52, 8, 8, decor=[("statue_sphinx", 1.0, 4.0, -90), ("urn_0", 7.4, 7.4, 0)]),
        R("R4", "Combat", 54, 65, 14, 12, cut=[(0, 0, 3, 3), (11, 9, 3, 3)],
          pillars=[(4.5, 3.5, "pillar_0"), (9.5, 3.5, "pillar_0"), (4.5, 8.5, "pillar_0"), (9.5, 8.5, "pillar_2")],
          big=("floor_big_4x4", 7, 6), decor=[("obelisk_0", 7.0, 11.0, 0), ("rubble_1", 11.0, 1.5, 0), ("urn_0", 0.6, 11.4, 0)]),
        R("R5", "Elite", 30, 66, 16, 13, pillars=[(x, y, "pillar_1") for x in (3.5, 12.5) for y in (3.0, 10.0)],
          big=("floor_big_4x4", 8, 6), decor=[("statue_sphinx", 8.0, 11.0, 180), ("obelisk_0", 1.0, 11.5, 0), ("obelisk_0", 15.0, 11.5, 0),
                                              ("sarcophagus_0", 1.5, 1.5, 90)]),
        R("F2", "Fork", 21, 59, 7, 6, decor=[("statue_jackal", 6.0, 1.0, 0)], braziers=False),
        R("R6a", "Combat", 3, 50, 13, 13, cut=[(0, 9, 4, 4)], pillars=[(4.5, 4.5, "pillar_0"), (8.5, 4.5, "pillar_0"), (8.5, 8.5, "pillar_2")],
          decor=[("sarcophagus_1", 1.5, 2.0, 0), ("urn_0", 12.4, 12.4, 0), ("rubble_0", 11.0, 1.5, 0)]),
        R("R6b", "Combat", 17, 38, 12, 12, pillars=[(x, y, "pillar_0") for x in (3.0, 9.0) for y in (3.5, 8.5)],
          big=("floor_big_2x2", 6, 6), decor=[("sarcophagus_0", 1.0, 6.0, 0), ("urn_1", 11.4, 0.6, 0), ("obelisk_0", 11.0, 6.0, 0)]),
        R("R7", "Choice", 14, 28, 8, 8, decor=[("statue_jackal", 1.0, 6.8, -90), ("urn_0", 7.4, 7.4, 0)]),
        R("Boss", "Boss", 31, 40, 18, 18, pillars=[(3.5, 4.5, "pillar_1"), (14.5, 4.5, "pillar_1"), (3.5, 10.5, "pillar_1"), (14.5, 10.5, "pillar_1")],
          decor=[("boss_dais", 9.0, 14.0, 180), ("statue_jackal", 5.0, 14.5, 180), ("statue_jackal", 13.0, 14.5, 180),
                 ("brazier_1", 1.5, 1.5, 0), ("brazier_1", 16.5, 1.5, 0), ("brazier_1", 1.5, 16.5, 0), ("brazier_1", 16.5, 16.5, 0)],
          big=[("floor_big_4x4", 9, 8), ("floor_big_2x2", 4, 8), ("floor_big_2x2", 14, 8), ("floor_big_2x2", 9, 3)],
          braziers=False, nmobs=10),
    ]
    corridors = [
        C("C1", "R0", "R1", 3, [(40, 10), (40, 12), (42, 12), (42, 14)],
          alcoves=[(2, [(40, 12), (35, 12)], [("urn_1", 35.5, 11.5, 0)])]),
        C("C2", "R1", "F1", 3, [(48, 21), (53, 21)]),
        C("C3", "F1", "R2a", 3, [(57, 25), (57, 30), (54, 30), (54, 33)]),
        C("C4", "F1", "R2b", 3, [(60, 21), (72, 21), (72, 28)],
          alcoves=[(2, [(66, 21), (66, 16)], [("statue_jackal", 65.5, 16.6, 0)])]),
        C("C5", "R2a", "R3", 3, [(57, 46), (57, 49), (63, 49), (63, 51)]),
        C("C6", "R2b", "R3", 3, [(73, 43), (73, 55), (68, 55)],
          alcoves=[(2, [(73, 50), (78, 50)], [("obelisk_0", 77.5, 49.5, 0)])]),
        C("C7", "R3", "R4", 3, [(64, 60), (64, 62), (61, 62), (61, 64)]),
        C("C8", "R4", "R5", 3, [(53, 70), (50, 70), (50, 73), (46, 73)]),
        C("C9", "R5", "F2", 3, [(29, 72), (24, 72), (24, 65)]),
        C("C10", "F2", "R6a", 3, [(20, 62), (18, 62), (18, 57), (16, 57)]),
        C("C11", "F2", "R6b", 3, [(24, 58), (24, 50)]),
        C("C12", "R6a", "R7", 3, [(9, 49), (9, 32), (13, 32)],
          alcoves=[(2, [(9, 40), (4, 40)], [("sarcophagus_0", 4.5, 39.0, 90)])]),
        C("C13", "R6b", "R7", 3, [(25, 37), (25, 32), (22, 32)]),
        C("C14", "R7", "Boss", 3, [(18, 27), (18, 24), (30, 24), (30, 33), (38, 33), (38, 39)],
          alcoves=[(2, [(18, 24), (13, 24)], [("brazier_0", 13.5, 23.5, 0)]), (2, [(38, 33), (43, 33)], [("statue_jackal", 42.5, 32.0, 90)])]),
    ]
    return dict(id="Necropolis_C", rooms=rooms, corridors=corridors, seed=37)


LAYOUTS = [layout_a, layout_b, layout_c]


# ====================================================================== assembler
def m(c):
    """cell coordinate -> metres (cell units -> metres)."""
    return c * CELL


def greedy_rects(cells):
    """Merge a set of (i, j) cells into maximal-ish rectangles: [(i0, j0, i1, j1)] inclusive."""
    left = set(cells)
    out = []
    for (i, j) in sorted(cells, key=lambda c: (c[1], c[0])):
        if (i, j) not in left:
            continue
        i1 = i
        while (i1 + 1, j) in left:
            i1 += 1
        j1 = j
        while all((k, j1 + 1) in left for k in range(i, i1 + 1)):
            j1 += 1
        for a in range(i, i1 + 1):
            for b in range(j, j1 + 1):
                left.discard((a, b))
        out.append((i, j, i1, j1))
    return out


def rot2(x, y, yaw):
    a = math.radians(yaw)
    return x * math.cos(a) - y * math.sin(a), x * math.sin(a) + y * math.cos(a)


def box_world(b, px, py, yaw):
    """Local col box (x0,y0,z0,x1,y1,z1) at pivot/yaw -> (cx, cy, cz, sx, sy, sz, yaw) in metres."""
    x0, y0, z0, x1, y1, z1 = b
    cx, cy = rot2((x0 + x1) / 2, (y0 + y1) / 2, yaw)
    yy = yaw % 360
    sx, sy = x1 - x0, y1 - y0
    if abs(yy - 90) < 1e-6 or abs(yy - 270) < 1e-6:
        return (px + cx, py + cy, (z0 + z1) / 2, sy, sx, z1 - z0, 0.0)
    if abs(yy) < 1e-6 or abs(yy - 180) < 1e-6:
        return (px + cx, py + cy, (z0 + z1) / 2, sx, sy, z1 - z0, 0.0)
    return (px + cx, py + cy, (z0 + z1) / 2, sx, sy, z1 - z0, yaw)


def footprint_cells(box):
    cx, cy, cz, sx, sy, sz, yaw = box
    r = max(sx, sy) / 2 if yaw else None
    hx, hy = (r, r) if r else (sx / 2, sy / 2)
    out = set()
    for i in range(int(math.floor((cx - hx) / CELL + 1e-6)), int(math.floor((cx + hx) / CELL - 1e-6)) + 1):
        for j in range(int(math.floor((cy - hy) / CELL + 1e-6)), int(math.floor((cy + hy) / CELL - 1e-6)) + 1):
            out.add((i, j))
    return out


class Plan:
    def __init__(self, spec, meta):
        self.spec, self.meta = spec, meta
        self.rnd = random.Random(spec.get("seed", 1))
        self.pieces = []      # (pid, x, y, z, yaw, scale)
        self.cols = []        # (cx, cy, cz, sx, sy, sz, yaw)
        self.floors = []      # (cx, cy, cz, sx, sy, sz)
        self.rooms = []
        self.gates = []
        self.nav_nodes = []
        self.nav_edges = []
        self.lights = []
        self.markers = []
        self.warn = []

    # ------------------------------------------------------------------ helpers
    def place(self, pid, x, y, z=0.0, yaw=0.0, scale=1.0, block=True):
        md = self.meta[pid]
        self.pieces.append((pid, x, y, z, yaw % 360, scale))
        for b in md["col"]:
            wb = box_world(b, x, y, yaw)
            wb = (wb[0], wb[1], wb[2] + z, wb[3], wb[4], wb[5], wb[6])
            self.cols.append(wb)
            if block:
                self.blocked |= footprint_cells(wb)
        for (lx, ly, lz, rng_studs, rgb, br) in md["lights"]:
            dx, dy = rot2(lx, ly, yaw)
            self.lights.append((x + dx, y + dy, z + lz, rng_studs, rgb, br))
        for (cid, (lx, ly, lz), sc) in md["children"]:
            dx, dy = rot2(lx, ly, yaw)
            self.pieces.append((cid, x + dx, y + dy, z + lz, yaw % 360, sc))
        for (x0, y0, x1, y1, zt) in md["floors"]:
            ax, ay = rot2(x0, y0, yaw)
            bx, by = rot2(x1, y1, yaw)
            lo_x, hi_x, lo_y, hi_y = min(ax, bx), max(ax, bx), min(ay, by), max(ay, by)
            self.floors.append(((lo_x + hi_x) / 2 + x, (lo_y + hi_y) / 2 + y, zt / 2, hi_x - lo_x, hi_y - lo_y, zt))

    # ------------------------------------------------------------------ build
    def build(self):
        spec = self.spec
        self.floor = set()
        self.owner = {}
        self.blocked = set()
        self.pit = set()
        self.area_cells = {}
        rooms = {r["id"]: r for r in spec["rooms"]}
        self.roomspec = rooms
        # carve rooms
        for r in spec["rooms"]:
            x0, y0, w, h = r["rect"]
            cells = {(i, j) for i in range(x0, x0 + w) for j in range(y0, y0 + h)}
            for (cx0, cy0, cw, ch) in r["cut"]:
                cells -= {(i, j) for i in range(x0 + cx0, x0 + cx0 + cw) for j in range(y0 + cy0, y0 + cy0 + ch)}
            for c in cells:
                if c in self.floor:
                    self.warn.append(f"room {r['id']} overlaps {self.owner[c]} at {c}")
                self.owner[c] = r["id"]
            self.floor |= cells
            self.area_cells[r["id"]] = set(cells)
        # carve corridors (centreline + alcoves)
        self.corr_rects = {}
        self.corr_paths = {}
        for c in spec["corridors"]:
            cells = set()
            rects = []
            for (w, pts, _dec) in [(c["w"], c["pts"], None)] + [(a[0], a[1], a[2]) for a in c["alcoves"]]:
                lo = -(w // 2)
                hi = lo + w - 1
                for (a, b) in zip(pts, pts[1:]):
                    i0, i1 = sorted((a[0], b[0]))
                    j0, j1 = sorted((a[1], b[1]))
                    rc = (i0 + lo, j0 + lo, i1 + hi, j1 + hi)
                    rects.append(rc)
                    for i in range(rc[0], rc[2] + 1):
                        for j in range(rc[1], rc[3] + 1):
                            cells.add((i, j))
            mine = set()
            for cell in cells:
                if cell in self.owner and self.owner[cell] != c["id"]:
                    continue                  # room interior (the corridor's mouth) stays the room's
                mine.add(cell)
                self.owner.setdefault(cell, c["id"])
            self.floor |= cells
            self.area_cells[c["id"]] = {x for x in mine if self.owner.get(x) == c["id"]}
            self.corr_rects[c["id"]] = rects
            off = 0.5 if c["w"] % 2 else 0.0
            self.corr_paths[c["id"]] = [((p[0] + off) * CELL, (p[1] + off) * CELL) for p in c["pts"]]
        self.find_doors()
        self.walls()
        self.floor_tiles()
        self.room_furniture()
        self.gates_and_arches()
        self.decor_auto()
        self.collision_and_floors()
        self.semantics()
        self.validate()
        return self

    # ------------------------------------------------------------------ doors
    def find_doors(self):
        """Door = corridor cells 4-adjacent to a room's interior. Grouped per (room, corridor) component."""
        self.doors = []          # dict(room, corr, cells, side, n)
        for rid, rcells in [(r["id"], self.area_cells[r["id"]]) for r in self.spec["rooms"]]:
            cand = {}
            for (i, j) in rcells:
                for s, (di, dj) in N4.items():
                    nb = (i + di, j + dj)
                    o = self.owner.get(nb)
                    if o and o != rid and o.startswith("C"):
                        cand.setdefault((o, s), set()).add(nb)
            for (corr, side), cells in cand.items():
                # split into connected runs
                left = set(cells)
                while left:
                    st = [left.pop()]
                    comp = set(st)
                    while st:
                        a = st.pop()
                        for (di, dj) in N4.values():
                            b = (a[0] + di, a[1] + dj)
                            if b in left:
                                left.discard(b)
                                comp.add(b)
                                st.append(b)
                    self.doors.append(dict(room=rid, corr=corr, cells=comp, side=side, n=len(comp)))
                    if len(comp) not in (2, 3):
                        self.warn.append(f"door {rid}/{corr} has {len(comp)} cells {sorted(comp)}")
        self.door_cells = set()
        for d in self.doors:
            self.door_cells |= d["cells"]
            xs = [c[0] for c in d["cells"]]
            ys = [c[1] for c in d["cells"]]
            d["cx"] = m((min(xs) + max(xs) + 1) / 2)
            d["cy"] = m((min(ys) + max(ys) + 1) / 2)
            d["yaw"] = 0.0 if d["side"] in ("N", "S") else 90.0

    # ------------------------------------------------------------------ walls
    def walls(self):
        F = self.floor
        wall = set()
        for (i, j) in F:
            for di in (-1, 0, 1):
                for dj in (-1, 0, 1):
                    c = (i + di, j + dj)
                    if c not in F:
                        wall.add(c)
        self.wall_cells = wall
        self.wall_info = {}
        for (i, j) in sorted(wall):
            mask = {s for s, (di, dj) in N4.items() if (i + di, j + dj) in F}
            x, y = m(i + 0.5), m(j + 0.5)
            if "N" in mask:
                pid = "wall_low_1" if self.rnd.random() < 0.15 else "wall_low_0"
                self.pieces.append((pid, x, y, 0.0, self.rnd.choice((0, 90, 180, 270)) if pid == "wall_low_0" else 0.0, 1.0))
                self.wall_info[(i, j)] = "low"
                continue
            if not mask:
                diag_n = (i - 1, j + 1) in F or (i + 1, j + 1) in F
                if diag_n:
                    self.pieces.append(("wall_low_0", x, y, 0.0, 0.0, 1.0))
                    self.wall_info[(i, j)] = "low"
                else:
                    self.pieces.append(("wall_cap_0", x, y, 0.0, 0.0, 1.0))
                    self.wall_info[(i, j)] = "cap"
                continue
            self.wall_info[(i, j)] = "tall"
            fs = frozenset(mask)
            if len(fs) == 1:
                s = next(iter(fs))
                pool = WALL_STYLES if s == "S" else WALL_STYLES[:3]
                tot = sum(w for _, w in pool)
                k = self.rnd.uniform(0, tot)
                for pid, wgt in pool:
                    k -= wgt
                    if k <= 0:
                        break
                self.pieces.append((pid, x, y, 0.0, TALL_FACE[s], 1.0))
                self.wall_info[(i, j)] = ("tall1", s)
            elif fs == {"S", "E"}:
                self.pieces.append(("wall_corner_0", x, y, 0.0, -90.0 % 360, 1.0))
            elif fs == {"S", "W"}:
                self.pieces.append(("wall_corner_0", x, y, 0.0, 180.0, 1.0))
            elif fs == {"E", "W"}:
                self.pieces.append(("wall_thin_0", x, y, 0.0, 90.0, 1.0))
            elif fs == {"S", "E", "W"}:
                self.pieces.append(("wall_end_0", x, y, 0.0, 180.0, 1.0))
            else:
                self.warn.append(f"unhandled wall mask {sorted(fs)} at {(i, j)}")

    # ------------------------------------------------------------------ floors
    def floor_tiles(self):
        covered = set()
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
        for c in sorted(self.floor):
            if c in covered:
                continue
            o = self.owner.get(c, "")
            if c in self.door_cells:
                pid = "floor_0"
            elif o.startswith("C"):
                pid = self.rnd.choices(("floor_1", "floor_0", "floor_2"), (60, 25, 15))[0]
            else:
                pid = self.rnd.choices(("floor_0", "floor_1", "floor_2", "floor_3"), (52, 36, 9, 3))[0]
            self.pieces.append((pid, m(c[0] + 0.5), m(c[1] + 0.5), 0.0, self.rnd.choice((0, 90, 180, 270)), 1.0))

    # ------------------------------------------------------------------ room furniture
    def room_furniture(self):
        for r in self.spec["rooms"]:
            x0, y0, w, h = r["rect"]
            for (px, py, pid) in r["pillars"]:
                self.place(pid, m(x0 + px), m(y0 + py), 0.0, self.rnd.choice((0, 90, 180, 270)))
            for (pid, px, py, yaw) in r["decor"]:
                self.place(pid, m(x0 + px), m(y0 + py), 0.0, yaw)
            if r["kind"] == "Boss":
                for (pid, px, py, yaw) in r["decor"]:
                    if pid == "boss_dais":
                        tx, ty = rot2(0, -3.6 + 1.6, yaw)
                        self.markers.append(("BossThrone", m(x0 + px) + tx, m(y0 + py) + ty, 0.4, yaw % 360))
            if r["kind"] == "Start":
                for (pid, px, py, yaw) in r["decor"]:
                    if pid == "entrance_0":
                        self.markers.append(("StartStairs", m(x0 + px), m(y0 + py), 0.0, yaw))
        for c in self.spec["corridors"]:
            for (w, pts, dec) in c["alcoves"]:
                for (pid, px, py, yaw) in dec:
                    self.place(pid, m(px), m(py), 0.0, yaw)
            for (pid, px, py, yaw) in c["decor"]:
                self.place(pid, m(px), m(py), 0.0, yaw)

    # ------------------------------------------------------------------ gates and arches
    def gates_and_arches(self):
        gid = 0
        rooms = self.roomspec
        corr = {c["id"]: c for c in self.spec["corridors"]}
        self.room_gates = {r: [] for r in rooms}
        for d in self.doors:
            r = rooms[d["room"]]
            n = d["n"]
            lintel = d["side"] != "S"
            pid = f"arch_{n}" if lintel else f"arch_{n}_lo"
            if n in (2, 3):
                self.place(pid, d["cx"], d["cy"], 0.0, d["yaw"], block=False)
            c = corr[d["corr"]]
            outward = c["frm"] == r["id"]           # leaving this room through the door
            need = r["kind"] in ("Combat", "Elite", "Boss") or (r["kind"] == "Fork" and outward)
            d["from"], d["to"] = (r["id"], c["id"]) if outward else (c["id"], r["id"])
            if not need or n not in (2, 3):
                continue
            gid += 1
            g = f"G{gid}"
            gpid = "gate_slab_3" if (r["kind"] == "Boss" and n == 3) else f"gate_bars_{n}"
            sx = n * CELL
            self.gates.append(dict(Id=g, box=(d["cx"], d["cy"], WALL_H / 2, sx, 1.0, WALL_H, d["yaw"]), From=d["from"], To=d["to"],
                                   Piece=gpid, room=r["id"]))
            self.room_gates[r["id"]].append(g)
            d["gate"] = g
            if r["kind"] == "Fork":
                # plinth beside the gate, inside the fork room, sign facing the room
                di, dj = N4[d["side"]]
                inx, iny = -di, -dj
                ax, ay = (1, 0) if d["side"] in ("N", "S") else (0, 1)
                half = n * CELL / 2
                px = d["cx"] + inx * 2.4 + ax * (half + 0.6)
                py = d["cy"] + iny * 2.4 + ay * (half + 0.6)
                yaw = {(0, 1): 0.0, (0, -1): 180.0, (1, 0): -90.0, (-1, 0): 90.0}[(inx, iny)]
                self.place("fork_plinth", px, py, 0.0, yaw)
                self.markers.append((f"ForkSign_{g}", px, py, 1.6, yaw))

    # ------------------------------------------------------------------ automatic decor (torches, braziers, sand, scatter)
    def near_door(self, c, r=2):
        for d in self.door_cells:
            if abs(d[0] - c[0]) <= r and abs(d[1] - c[1]) <= r:
                return True
        return False

    def decor_auto(self):
        F = self.floor
        rnd = self.rnd
        # torches on single-faced tall walls: every 3rd-4th cell along corridors and on rooms' north walls
        cnt = 0
        for (i, j), info in sorted(self.wall_info.items()):
            if not (isinstance(info, tuple) and info[0] == "tall1"):
                continue
            s = info[1]
            di, dj = N4[s]
            fc = (i + di, j + dj)
            o = self.owner.get(fc, "")
            if fc in self.door_cells or self.near_door(fc, 1):
                continue
            step = 3 if o.startswith("C") else 4
            if (i + j) % step != 0:
                continue
            if fc in self.blocked:
                continue
            x, y = m(i + 0.5) + di * 1.5, m(j + 0.5) + dj * 1.5
            self.place("torch_0", x, y, 0.0, TALL_FACE[s], block=False)
            cnt += 1
        # room corner braziers
        for r in self.spec["rooms"]:
            if not r["braziers"]:
                continue
            cells = self.area_cells[r["id"]]
            x0, y0, w, h = r["rect"]
            for (cx, cy) in ((x0 + 1, y0 + 1), (x0 + w - 2, y0 + 1), (x0 + 1, y0 + h - 2), (x0 + w - 2, y0 + h - 2)):
                c = (cx, cy)
                if c in cells and c not in self.blocked and not self.near_door(c, 1):
                    self.place("brazier_0", m(cx + 0.5), m(cy + 0.5), 0.0, 0.0)
        # sand drifts and scatter along walls
        for c in sorted(F):
            if c in self.blocked or c in self.door_cells or c in self.pit or self.near_door(c, 1):
                continue
            o = self.owner.get(c, "")
            walls = [s for s, (di, dj) in N4.items() if (c[0] + di, c[1] + dj) not in F]
            x, y = m(c[0] + 0.5), m(c[1] + 0.5)
            p_sand = 0.2 if o.startswith("C") else 0.1
            if walls and rnd.random() < p_sand:
                s = rnd.choice(walls)
                yaw = {"N": 180.0, "S": 0.0, "E": 90.0, "W": -90.0}[s]
                self.pieces.append(("sand_2", x, y, 0.0, yaw % 360, 1.0))
            elif not walls and rnd.random() < 0.025:
                self.pieces.append(("sand_0", x, y, 0.0, rnd.choice((0, 90, 180, 270)), 1.0))
            elif walls and o.startswith("R") and rnd.random() < 0.05:
                s = walls[0]
                di, dj = N4[s]
                pid = rnd.choice(("urn_0", "urn_1", "rubble_0"))
                self.place(pid, x + di * 0.7, y + dj * 0.7, 0.0, rnd.uniform(0, 360) // 15 * 15)

    # ------------------------------------------------------------------ collision + floor slabs
    def collision_and_floors(self):
        border = {c for c in self.wall_cells}
        for (i0, j0, i1, j1) in greedy_rects(border):
            x0, y0, x1, y1 = m(i0), m(j0), m(i1 + 1), m(j1 + 1)
            self.cols.append(((x0 + x1) / 2, (y0 + y1) / 2, WALL_H / 2, x1 - x0, y1 - y0, WALL_H, 0.0))
        walk = self.floor - self.pit
        for (i0, j0, i1, j1) in greedy_rects(walk):
            x0, y0, x1, y1 = m(i0), m(j0), m(i1 + 1), m(j1 + 1)
            self.floors.append(((x0 + x1) / 2, (y0 + y1) / 2, -1.0 / 3, x1 - x0, y1 - y0, 2.0 / 3))

    # ------------------------------------------------------------------ rooms, spawns, nav
    def semantics(self):
        rooms = self.roomspec
        corr = {c["id"]: c for c in self.spec["corridors"]}
        nexts = {}
        for c in self.spec["corridors"]:
            nexts.setdefault(c["frm"], []).append(c["id"])
            nexts[c["id"]] = [c["to"]]
        node_index = {}

        def node(p):
            key = (round(p[0], 2), round(p[1], 2))
            if key not in node_index:
                node_index[key] = len(self.nav_nodes)
                self.nav_nodes.append((p[0], p[1], 0.0))
            return node_index[key]

        def edge(a, b):
            if a != b and (a, b) not in self.nav_edges and (b, a) not in self.nav_edges:
                self.nav_edges.append((a, b))
        hubs = {}
        for r in self.spec["rooms"]:
            rid = r["id"]
            x0, y0, w, h = r["rect"]
            cells = self.area_cells[rid]
            cx, cy = m(x0 + w / 2), m(y0 + h / 2)
            free = [c for c in cells if c not in self.blocked]
            entry = [d for d in self.doors if d["room"] == rid and d.get("to") == rid]
            if r["pit"]:
                px, py = m(x0 + r["pit"][0]), m(y0 + r["pit"][1])
                ring = [(px - 8.5, py - 8.5), (px - 8.5, py + 8.5), (px + 8.5, py + 8.5), (px + 8.5, py - 8.5)]
                hs = [node(p) for p in ring]
                for k in range(4):
                    edge(hs[k], hs[(k + 1) % 4])
            else:
                hs = [node((cx, cy))]
            hubs[rid] = hs
            # reward spot: nearest free cell to the centre (in front of the pit / dais)
            if r["reward"]:
                rw = (m(x0 + r["reward"][0]), m(y0 + r["reward"][1]))
            else:
                best = min(free, key=lambda c: (m(c[0] + 0.5) - cx) ** 2 + (m(c[1] + 0.5) - cy) ** 2)
                rw = (m(best[0] + 0.5), m(best[1] + 0.5))
            # player spawns
            ps = []
            if r["spawns"]:
                ps = [(m(x0 + a), m(y0 + b)) for a, b in r["spawns"]]
            elif entry and r["kind"] in ("Combat", "Elite", "Boss"):
                d = entry[0]
                di, dj = N4[d["side"]]
                inx, iny = -di, -dj
                ax, ay = (1, 0) if d["side"] in ("N", "S") else (0, 1)
                for along in ((-1.6, 1.6) if r["kind"] != "Boss" else (-4.5, -1.5, 1.5, 4.5)):
                    ps.append((d["cx"] + inx * 4.5 + ax * along, d["cy"] + iny * 4.5 + ay * along))
            # mob spawns: farthest-point sampling over open cells away from the entry
            ms = []
            if r["kind"] in ("Combat", "Elite", "Boss"):
                F = self.floor
                cand = []
                for c in free:
                    if any((c[0] + a, c[1] + b) not in F or (c[0] + a, c[1] + b) in self.blocked for a in (-1, 0, 1) for b in (-1, 0, 1)):
                        continue
                    if any(abs(c[0] - dc[0]) + abs(c[1] - dc[1]) < 5 for d in entry for dc in d["cells"]):
                        continue
                    cand.append(c)
                n = r["nmobs"] or (10 if r["kind"] == "Combat" else 8 if r["kind"] == "Elite" else 10)
                if cand:
                    cand.sort()
                    far = min(cand, key=lambda c: (m(c[0] + 0.5) - cx) ** 2 + (m(c[1] + 0.5) - cy) ** 2)
                    picks = [far]
                    while len(picks) < min(n, len(cand)):
                        best = max(cand, key=lambda c: min((c[0] - p[0]) ** 2 + (c[1] - p[1]) ** 2 for p in picks))
                        picks.append(best)
                    ms = [(m(c[0] + 0.5), m(c[1] + 0.5)) for c in picks]
                if len(ms) < 6:
                    self.warn.append(f"{rid}: only {len(ms)} mob spawns")
            if r["kind"] == "Choice":
                ex = entry[0] if entry else None
                yaw = {"N": 180.0, "S": 0.0, "E": -90.0, "W": 90.0}[ex["side"]] if ex else 0.0
                # face the visitor: the stall / shrine front (+Y) points toward the entry door
                self.markers.append(("Choice", rw[0], rw[1], 0.0, yaw))
            self.rooms.append(dict(Id=rid, Kind=r["kind"], rect=(m(x0), m(y0), m(x0 + w), m(y0 + h)), Center=(cx, cy, 0.0),
                                   PlayerSpawns=[(p[0], p[1], 0.0) for p in ps], MobSpawns=[(p[0], p[1], 0.0) for p in ms],
                                   Gates=list(self.room_gates.get(rid, [])), RewardSpot=(rw[0], rw[1], 0.0) if r["kind"] != "Corridor" else None,
                                   Next=nexts.get(rid, []), Boxes=[(m(a), m(b), m(c + 1), m(d + 1)) for a, b, c, d in greedy_rects(cells)]))
        for c in self.spec["corridors"]:
            cells = self.area_cells[c["id"]]
            xs = [a for a, _ in cells]
            ys = [b for _, b in cells]
            path = self.corr_paths[c["id"]]
            ids = [node(p) for p in path]
            for a, b in zip(ids, ids[1:]):
                edge(a, b)
            # door ends -> room hubs
            for end, rid in ((ids[0], c["frm"]), (ids[-1], c["to"])):
                p = self.nav_nodes[end]
                h = min(hubs[rid], key=lambda k: (self.nav_nodes[k][0] - p[0]) ** 2 + (self.nav_nodes[k][1] - p[1]) ** 2)
                edge(end, h)
            mid = path[len(path) // 2]
            self.rooms.append(dict(Id=c["id"], Kind="Corridor", rect=(m(min(xs)), m(min(ys)), m(max(xs) + 1), m(max(ys) + 1)),
                                   Center=(mid[0], mid[1], 0.0), PlayerSpawns=[], MobSpawns=[], Gates=[], RewardSpot=None,
                                   Next=nexts.get(c["id"], []), Boxes=[(m(a), m(b), m(cc + 1), m(d + 1)) for a, b, cc, d in greedy_rects(cells)]))

    # ------------------------------------------------------------------ validation
    def validate(self):
        F = self.floor - self.pit
        rooms = self.roomspec
        start = next(r for r in self.spec["rooms"] if r["kind"] == "Start")
        boss = next(r for r in self.spec["rooms"] if r["kind"] == "Boss")
        s = next(iter(self.area_cells[start["id"]]))
        seen = {s}
        st = [s]
        while st:
            a = st.pop()
            for (di, dj) in N4.values():
                b = (a[0] + di, a[1] + dj)
                if b in F and b not in seen:
                    seen.add(b)
                    st.append(b)
        if not (self.area_cells[boss["id"]] & seen):
            self.warn.append("boss hall NOT reachable from start")
        unreached = (F - seen)
        if unreached:
            self.warn.append(f"{len(unreached)} floor cells unreachable")
        # nav edges vs blockers
        for (a, b) in self.nav_edges:
            pa, pb = self.nav_nodes[a], self.nav_nodes[b]
            n = int(max(abs(pa[0] - pb[0]), abs(pa[1] - pb[1])) / 0.5) + 1
            for k in range(n + 1):
                t = k / n
                x, y = pa[0] + (pb[0] - pa[0]) * t, pa[1] + (pb[1] - pa[1]) * t
                hit = None
                for (cx, cy, cz, sx, sy, sz, yaw) in self.cols:
                    if abs(x - cx) < sx / 2 + 0.6 and abs(y - cy) < sy / 2 + 0.6 and cz - sz / 2 < 1.0:
                        hit = (cx, cy)
                        break
                if hit:
                    self.warn.append(f"nav edge {a}-{b} ({pa[0]:.0f},{pa[1]:.0f})->({pb[0]:.0f},{pb[1]:.0f}) blocked near {hit[0]:.1f},{hit[1]:.1f}")
                    break
        # props standing in doorways
        door_zone = set()
        for d in self.doors:
            for (i, j) in d["cells"]:
                di, dj = N4[d["side"]]
                door_zone |= {(i, j), (i - di, j - dj)}
        for b in self.cols:
            if b[5] < 3.9 or (b[3] < 2.9 and b[4] < 2.9):
                hit = footprint_cells(b) & door_zone
                if hit and not (b[3] < 1.2 and b[4] > 3.0) and not (b[4] < 1.2 and b[3] > 3.0):
                    self.warn.append(f"blocker {tuple(round(x, 1) for x in b[:2])} in a doorway {sorted(hit)[:2]}")
        # path depth: encounters along any path
        kinds = {r["Id"]: r["Kind"] for r in self.rooms}
        nxt = {r["Id"]: r["Next"] for r in self.rooms}

        def paths(rid):
            if kinds[rid] == "Boss":
                return [[rid]]
            out = []
            for n in nxt[rid]:
                for p in paths(n):
                    out.append([rid] + p)
            return out
        self.paths = paths(start["id"])
        for p in self.paths:
            enc = [x for x in p if kinds[x] in ("Combat", "Elite", "Choice", "Boss")]
            if len(enc) != 8:
                self.warn.append(f"path with {len(enc)} encounters: {enc}")
        # rooms vs size rule
        for r in self.spec["rooms"]:
            if r["kind"] in ("Combat", "Elite"):
                _, _, w, h = r["rect"]
                if not (10 <= w <= 17 and 9 <= h <= 14):
                    self.warn.append(f"{r['id']} size {w}x{h} outside 10x10..16x14")


def assemble(spec, meta):
    return Plan(spec, meta).build()
