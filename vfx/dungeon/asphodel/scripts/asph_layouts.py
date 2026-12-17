"""Asphodel Depths layouts: hand-placed rooms and corridors on the 3 m cell grid (same authoring format and room-kind
rules as the Necropolis: Start, forks, 8 counted rooms on every path, an Elite chamber and a Boss hall with a
BossThrone), assembled by the Necropolis assembler (vfx/dungeon/necropolis/scripts/layouts.py, imported read-only)
extended here with the Styx:

  water   = [(lx, ly, w, h, axis)]   room-local cells of river (axis "x" / "y": the current's direction); not walkable,
            invisible collision like the burial pit, water_0 + water_bank_0 pieces
  bridges = [(lx, ly, w, h)]         cells of that river spanned by a bridge (walkable, bridge_0 / bridge_1 pieces);
            every bridge is at least 2 cells wide (balustrades on both edges)

Authoring units: CELLS. Room rect = (x0, y0, w, h) (x right, y = north = Roblox -Z). Corridor points are centreline
cells (width 3). Decor = (pieceId, x, y, yaw) in cells from the room's (x0, y0) corner (cell centre = +0.5).
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import asph_common  # noqa: E402,F401  (puts the Necropolis scripts on sys.path)
import layouts as NL  # noqa: E402  (the Necropolis assembler, read-only)

from asph_common import CELL  # noqa: E402

N4 = NL.N4
m = NL.m
R, C = NL.R, NL.C
ROOM_H = NL.ROOM_H
WATER_COL_H = 2.0          # metres, like the burial pit's collision (6 studs: the runtime raises it into a barrier)
BANK_YAW = {"N": 0.0, "E": -90.0, "S": 180.0, "W": 90.0}


# ====================================================================== the layouts
def layout_a():
    """A: the Styx crossing. North from the stair; the first fork comes at once (west hall | east ossuary), the halves
    meet in a cross hall, then a shrine, the river hall (an E-W Styx channel, two bridges), the Elite round a Styx pool,
    the second fork, a last shrine, and the boss hall with the river running down both flanks."""
    rooms = [
        R("R0", "Start", 40, 2, 10, 8, decor=[("entrance_0", 1.5, 4.0, -90), ("brazier_1", 1.2, 1.2, 0), ("brazier_1", 1.2, 6.8, 0),
                                               ("statue_jackal", 9.1, 4.0, 90), ("urn_0", 9.4, 0.6, 0), ("urn_1", 9.4, 7.4, 0),
                                               ("sand_1", 6.5, 1.2, 0)],
          braziers=False, spawns=[(5.0, 3.5), (6.5, 3.5), (5.0, 5.0), (6.5, 5.0)]),
        R("F1", "Fork", 42, 14, 7, 6, decor=[("obelisk_0", 3.5, 5.2, 0), ("urn_1", 0.6, 0.6, 0), ("urn_1", 6.4, 0.6, 0)], braziers=False),
        R("R1a", "Combat", 22, 12, 14, 11, pillars=[(x, y, "pillar_0") for x in (3.5, 10.5) for y in (2.5, 8.5)],
          big=("floor_big_2x2", 7, 6), decor=[("sarcophagus_0", 1.2, 5.5, 0), ("rubble_1", 7.0, 1.2, 0), ("urn_0", 0.6, 0.6, 0),
                                                ("sand_0", 12.5, 1.5, 0)]),
        R("R1b", "Combat", 55, 12, 13, 12, cut=[(10, 9, 3, 3)], pillars=[(3.5, 3.5, "pillar_1"), (9.5, 3.5, "pillar_1"), (3.5, 8.5, "pillar_1")],
          decor=[("sarcophagus_1", 11.5, 6.0, 0), ("statue_jackal", 12.0, 1.0, 90), ("urn_0", 0.6, 11.4, 0), ("rubble_0", 6.5, 1.5, 0)]),
        R("R2", "Combat", 38, 30, 15, 12, cut=[(0, 0, 3, 3), (12, 0, 3, 3)],
          pillars=[(4.5, 3.5, "pillar_0"), (10.5, 3.5, "pillar_0"), (4.5, 8.5, "pillar_0"), (10.5, 8.5, "pillar_0")],
          big=("floor_big_4x4", 8, 6), decor=[("statue_jackal", 4.6, 11.0, 180), ("statue_jackal", 10.4, 11.0, 180), ("urn_1", 0.6, 11.4, 0), ("urn_1", 14.4, 11.4, 0),
                                                ("sand_2", 1.5, 6.0, 270)]),
        R("R3", "Choice", 41, 47, 9, 8, decor=[("statue_jackal", 1.0, 6.5, -90), ("statue_jackal", 8.0, 6.5, 90), ("urn_0", 0.6, 0.6, 0),
                                                ("urn_0", 8.4, 0.6, 0)]),
        R("R4", "Combat", 36, 60, 17, 14, water=[(0, 6, 17, 2, "x")], bridges=[(7, 6, 3, 2), (13, 6, 2, 2)],
          pillars=[(2.5, 2.5, "pillar_0"), (14.5, 2.5, "pillar_0"), (2.5, 11.5, "pillar_0"), (14.5, 11.5, "pillar_0")],
          decor=[("obelisk_0", 4.0, 12.5, 0), ("obelisk_0", 12.0, 12.5, 0), ("sand_1", 11.0, 3.3, 0), ("urn_1", 0.6, 0.6, 0),
                 ("rubble_0", 4.5, 4.0, 0), ("sarcophagus_0", 15.5, 9.5, 0)]),
        R("R5", "Elite", 34, 80, 16, 13, pit=(8, 6),
          decor=[("statue_sphinx", 1.2, 6.5, -90), ("statue_sphinx", 14.8, 6.5, 90), ("obelisk_0", 1.0, 11.8, 0), ("obelisk_0", 15.0, 11.8, 0),
                 ("urn_0", 0.6, 0.6, 0), ("urn_0", 15.4, 0.6, 0)]),
        R("F2", "Fork", 38, 99, 7, 6, decor=[("statue_jackal", 3.5, 5.0, 180), ("urn_0", 0.6, 5.4, 0)], braziers=False),
        R("R6a", "Combat", 18, 96, 14, 12, cut=[(0, 0, 4, 4)], pillars=[(6.5, 4.0, "pillar_2"), (10.5, 8.5, "pillar_0"), (6.5, 8.5, "pillar_0")],
          decor=[("sarcophagus_0", 1.5, 8.0, 0), ("urn_1", 13.4, 0.6, 0), ("rubble_1", 9.0, 1.5, 0), ("sand_0", 2.0, 5.5, 0)]),
        R("R6b", "Combat", 51, 97, 13, 11, pillars=[(x, y, "pillar_1") for x in (3.5, 9.5) for y in (2.5, 8.5)],
          big=("floor_big_2x2", 7, 6), decor=[("sarcophagus_1", 12.0, 5.5, 0), ("urn_0", 0.6, 10.4, 0), ("statue_jackal", 12.0, 1.0, 90)]),
        R("R7", "Choice", 37, 116, 9, 8, decor=[("statue_sphinx", 4.5, 1.0, 0), ("urn_1", 8.4, 7.4, 0), ("urn_0", 8.4, 0.6, 0)]),
        R("Boss", "Boss", 32, 130, 18, 18, water=[(0, 0, 2, 18, "y"), (16, 0, 2, 18, "y")],
          pillars=[(3.5, 4.5, "pillar_0"), (14.5, 4.5, "pillar_0"), (3.5, 10.5, "pillar_0"), (14.5, 10.5, "pillar_0")],
          decor=[("boss_dais", 9.0, 14.0, 180), ("statue_jackal", 5.0, 14.5, 180), ("statue_jackal", 13.0, 14.5, 180),
                 ("brazier_1", 3.2, 1.5, 0), ("brazier_1", 14.8, 1.5, 0), ("brazier_1", 3.2, 16.5, 0), ("brazier_1", 14.8, 16.5, 0)],
          big=[("floor_big_4x4", 9, 8), ("floor_big_2x2", 5, 8), ("floor_big_2x2", 13, 8), ("floor_big_2x2", 9, 3)],
          braziers=False, nmobs=10),
    ]
    corridors = [
        C("C1", "R0", "F1", 3, [(45, 10), (45, 13)]),
        C("C2a", "F1", "R1a", 3, [(41, 16), (36, 16)]),
        C("C2b", "F1", "R1b", 3, [(49, 16), (54, 16)]),
        C("C3a", "R1a", "R2", 3, [(28, 23), (28, 35), (37, 35)], alcoves=[(2, [(28, 29), (23, 29)], [("obelisk_0", 23.5, 29.0, 0)])]),
        C("C3b", "R1b", "R2", 3, [(61, 24), (61, 35), (53, 35)], alcoves=[(2, [(61, 29), (66, 29)], [("statue_jackal", 65.5, 28.5, 90)])]),
        C("C4", "R2", "R3", 3, [(45, 42), (45, 46)]),
        C("C5", "R3", "R4", 3, [(44, 55), (44, 59)]),
        C("C6", "R4", "R5", 3, [(44, 74), (44, 79)]),
        C("C7", "R5", "F2", 3, [(41, 93), (41, 98)]),
        C("C8a", "F2", "R6a", 3, [(37, 101), (32, 101)]),
        C("C8b", "F2", "R6b", 3, [(45, 101), (50, 101)]),
        C("C9a", "R6a", "R7", 3, [(25, 108), (25, 119), (36, 119)], alcoves=[(2, [(25, 113), (20, 113)], [("sarcophagus_1", 20.5, 112.5, 90)])]),
        C("C9b", "R6b", "R7", 3, [(57, 108), (57, 119), (46, 119)], alcoves=[(2, [(57, 113), (62, 113)], [("obelisk_0", 61.5, 113.0, 0)])]),
        C("C10", "R7", "Boss", 3, [(41, 124), (41, 129)],
          alcoves=[(2, [(41, 126), (37, 126)], [("brazier_0", 37.5, 126.0, 0)]), (2, [(42, 126), (46, 126)], [("brazier_0", 45.5, 126.0, 0)])]),
    ]
    return dict(id="Asphodel_A", rooms=rooms, corridors=corridors, seed=101)


def layout_b():
    """B: the meadow road. East along the south from a stair in the west, the first fork north | east around a
    spine, the halves meet at the shrine island in a moat of the Styx, the second fork west | east, the Elite between
    them, then the river hall (a north-south channel, bridged at the exit), a shrine and the boss hall back west."""
    rooms = [
        R("R0", "Start", 2, 4, 9, 9, decor=[("entrance_0", 1.5, 4.5, -90), ("brazier_1", 2.0, 1.2, 0), ("brazier_1", 2.0, 7.8, 0),
                                             ("obelisk_0", 7.8, 7.8, 0), ("urn_0", 8.4, 0.6, 0), ("sand_0", 7.5, 1.5, 0)],
          braziers=False, spawns=[(5.0, 3.5), (6.5, 3.5), (5.0, 5.5), (6.5, 5.5)]),
        R("R1", "Combat", 17, 2, 14, 12, cut=[(0, 0, 3, 3), (11, 9, 3, 3)],
          pillars=[(4.5, 4.5, "pillar_0"), (9.5, 4.5, "pillar_0"), (4.5, 8.5, "pillar_2"), (9.5, 8.5, "pillar_0")],
          big=("floor_big_2x2", 7, 6), decor=[("sarcophagus_0", 1.2, 9.0, 0), ("urn_1", 13.4, 0.6, 0), ("rubble_0", 12.0, 4.0, 0),
                                                ("sand_1", 7.0, 1.2, 0)]),
        R("F1", "Fork", 37, 5, 7, 7, decor=[("obelisk_0", 1.0, 1.0, 0), ("urn_1", 0.6, 6.4, 0)], braziers=False),
        R("R2a", "Combat", 34, 18, 13, 11, pillars=[(x, y, "pillar_1") for x in (3.5, 9.5) for y in (2.5, 8.5)],
          decor=[("statue_sphinx", 6.5, 9.0, 180), ("urn_0", 0.6, 10.4, 0), ("sand_1", 6.5, 1.3, 0), ("sand_2", 12.5, 5.5, 90)]),
        R("R2b", "Combat", 50, 2, 14, 12, pit=(7, 6), decor=[("statue_jackal", 1.0, 1.4, 45), ("statue_jackal", 13.0, 1.4, -45),
                                                              ("urn_1", 0.6, 11.4, 0), ("obelisk_0", 13.0, 10.8, 0)]),
        R("R3", "Choice", 51, 22, 11, 11, water=[(2, 2, 7, 1, "x"), (2, 8, 7, 1, "x"), (2, 3, 1, 5, "y"), (8, 3, 1, 5, "y")],
          bridges=[(2, 4, 1, 3), (4, 2, 3, 1), (4, 8, 3, 1)],
          decor=[("statue_jackal", 0.8, 9.8, -45), ("statue_jackal", 10.2, 9.8, 45), ("urn_0", 0.6, 0.6, 0), ("urn_0", 10.4, 0.6, 0),
                 ("sand_0", 10.0, 5.5, 0)], braziers=False),
        R("F2", "Fork", 53, 38, 7, 6, decor=[("statue_jackal", 3.5, 5.0, 180), ("urn_1", 0.6, 0.6, 0)], braziers=False),
        R("R4a", "Combat", 34, 36, 14, 12, cut=[(0, 8, 4, 4)], pillars=[(5.5, 3.5, "pillar_0"), (9.5, 3.5, "pillar_0"), (9.5, 8.5, "pillar_2")],
          big=("floor_big_2x2", 8, 6), decor=[("sarcophagus_1", 1.5, 3.0, 0), ("urn_1", 13.4, 0.6, 0), ("rubble_0", 12.0, 10.5, 0)]),
        R("R4b", "Combat", 65, 36, 13, 12, pillars=[(x, y, "pillar_0") for x in (3.0, 10.0) for y in (3.0, 9.0)],
          decor=[("sarcophagus_0", 6.5, 1.5, 90), ("urn_0", 12.4, 11.4, 0), ("statue_jackal", 12.0, 5.5, 90), ("sand_1", 3.0, 10.7, 0)]),
        R("R5", "Elite", 49, 54, 16, 13, cut=[(0, 0, 3, 3), (13, 0, 3, 3), (0, 10, 3, 3), (13, 10, 3, 3)],
          pillars=[(4.5, 3.5, "pillar_1"), (11.5, 3.5, "pillar_1"), (4.5, 9.5, "pillar_1"), (11.5, 9.5, "pillar_1")],
          big=("floor_big_4x4", 8, 6), decor=[("statue_jackal", 3.6, 11.6, 180), ("statue_jackal", 12.4, 11.6, 180), ("urn_1", 3.6, 0.6, 0), ("urn_1", 12.4, 0.6, 0)]),
        R("R6", "Combat", 48, 72, 17, 12, water=[(3, 0, 2, 12, "y")], bridges=[(3, 5, 2, 3), (3, 0, 2, 2)],
          pillars=[(9.5, 3.5, "pillar_0"), (13.5, 3.5, "pillar_0"), (9.5, 8.5, "pillar_0"), (13.5, 8.5, "pillar_0")],
          decor=[("statue_sphinx", 11.5, 10.8, 180), ("sarcophagus_1", 1.2, 9.5, 0), ("urn_0", 16.4, 0.6, 0), ("sand_2", 16.0, 6.0, 90),
                 ("rubble_0", 1.5, 2.5, 0)]),
        R("R7", "Choice", 33, 74, 9, 8, decor=[("statue_jackal", 1.0, 6.5, -90), ("urn_0", 0.6, 0.6, 0), ("urn_1", 8.4, 0.6, 0)]),
        R("Boss", "Boss", 14, 86, 18, 18, pillars=[(x, y, "pillar_1") for x in (3.5, 14.5) for y in (3.5, 8.5, 13.0)],
          decor=[("boss_dais", 9.0, 14.0, 180), ("statue_sphinx", 2.8, 15.0, 180), ("statue_sphinx", 15.2, 15.0, 180),
                 ("brazier_1", 1.5, 1.5, 0), ("brazier_1", 16.5, 1.5, 0), ("brazier_1", 6.0, 16.6, 0), ("brazier_1", 12.0, 16.6, 0)],
          big=[("floor_big_4x4", 9, 8), ("floor_big_2x2", 9, 3)], braziers=False, nmobs=10),
    ]
    corridors = [
        C("C1", "R0", "R1", 3, [(11, 8), (16, 8)]),
        C("C2", "R1", "F1", 3, [(31, 8), (36, 8)]),
        C("C3a", "F1", "R2a", 3, [(40, 12), (40, 17)]),
        C("C3b", "F1", "R2b", 3, [(44, 8), (49, 8)]),
        C("C4a", "R2a", "R3", 3, [(47, 27), (50, 27)]),
        C("C4b", "R2b", "R3", 3, [(56, 14), (56, 21)]),
        C("C5", "R3", "F2", 3, [(56, 33), (56, 37)]),
        C("C6a", "F2", "R4a", 3, [(52, 41), (48, 41)]),
        C("C6b", "F2", "R4b", 3, [(60, 41), (64, 41)]),
        C("C7a", "R4a", "R5", 3, [(41, 48), (41, 60), (48, 60)], alcoves=[(2, [(41, 54), (36, 54)], [("sarcophagus_0", 36.5, 53.0, 90)])]),
        C("C7b", "R4b", "R5", 3, [(71, 48), (71, 60), (65, 60)], alcoves=[(2, [(71, 54), (76, 54)], [("obelisk_0", 75.5, 54.0, 0)])]),
        C("C8", "R5", "R6", 3, [(56, 67), (56, 71)]),
        C("C9", "R6", "R7", 3, [(47, 78), (42, 78)]),
        C("C10", "R7", "Boss", 3, [(37, 82), (37, 90), (32, 90)], alcoves=[(2, [(37, 86), (42, 86)], [("brazier_0", 41.5, 86.0, 0)])]),
    ]
    return dict(id="Asphodel_B", rooms=rooms, corridors=corridors, seed=211)


def layout_c():
    """C: the delta. A north-east climb: two halls (the second round a Styx pool), a shrine, the first fork west |
    east, the Elite in the twin-channel hall (bridged on both flanks), the second fork, the shrine island moated on
    three sides, and the boss hall with the Styx running behind Hades' throne."""
    rooms = [
        R("R0", "Start", 2, 2, 10, 8, decor=[("entrance_0", 1.5, 4.0, -90), ("brazier_1", 1.5, 1.2, 0), ("brazier_1", 1.5, 6.8, 0),
                                              ("obelisk_0", 8.8, 6.8, 0), ("urn_1", 9.4, 0.6, 0)],
          braziers=False, spawns=[(5.5, 3.5), (7.0, 3.5), (5.5, 5.0), (7.0, 5.0)]),
        R("R1", "Combat", 17, 1, 13, 11, pillars=[(x, y, "pillar_0") for x in (3.0, 10.0) for y in (2.5, 8.5)],
          big=("floor_big_2x2", 6, 6), decor=[("sarcophagus_1", 6.5, 9.8, 90), ("urn_0", 12.4, 0.6, 0), ("rubble_0", 1.5, 5.5, 0),
                                                  ("sand_2", 11.5, 5.5, 90)]),
        R("R2", "Combat", 36, 0, 14, 13, pit=(7, 6), decor=[("statue_jackal", 1.0, 11.4, -45), ("statue_jackal", 13.0, 11.4, 45),
                                                             ("urn_1", 13.4, 0.6, 0), ("obelisk_0", 1.0, 1.0, 0)]),
        R("R3", "Choice", 40, 18, 8, 8, decor=[("statue_sphinx", 1.0, 4.5, -90), ("urn_0", 7.4, 7.4, 0), ("urn_0", 7.4, 0.6, 0)]),
        R("F1", "Fork", 41, 31, 7, 6, decor=[("obelisk_0", 3.5, 5.2, 0), ("urn_1", 0.6, 0.6, 0)], braziers=False),
        R("R4a", "Combat", 22, 30, 14, 12, cut=[(10, 0, 4, 3)], pillars=[(3.5, 3.5, "pillar_1"), (3.5, 8.5, "pillar_1"), (8.5, 8.5, "pillar_1")],
          decor=[("sarcophagus_0", 8.0, 2.0, 90), ("urn_0", 0.6, 11.4, 0), ("rubble_1", 9.0, 10.5, 0), ("sand_0", 12.0, 7.5, 0)]),
        R("R4b", "Combat", 53, 30, 14, 12, pillars=[(x, y, "pillar_0") for x in (3.5, 10.5) for y in (3.0, 9.0)],
          big=("floor_big_4x4", 7, 6), decor=[("statue_jackal", 13.0, 6.0, 90), ("urn_1", 13.4, 11.4, 0), ("urn_0", 0.6, 0.6, 0)]),
        R("R5", "Elite", 36, 47, 17, 14, water=[(3, 0, 2, 14, "y"), (12, 0, 2, 14, "y")], bridges=[(3, 3, 2, 4), (12, 3, 2, 4)],
          pillars=[(7.5, 3.5, "pillar_0"), (9.5, 10.5, "pillar_0"), (7.5, 10.5, "pillar_0"), (9.5, 3.5, "pillar_0")],
          big=("floor_big_2x2", 8, 7), decor=[("obelisk_0", 1.2, 12.5, 0), ("obelisk_0", 15.8, 12.5, 0), ("statue_sphinx", 1.0, 9.5, 0),
                                                ("sarcophagus_1", 16.0, 9.5, 0), ("urn_0", 0.6, 0.6, 0), ("urn_0", 16.4, 0.6, 0)]),
        R("F2", "Fork", 41, 66, 7, 6, decor=[("statue_jackal", 3.5, 5.0, 180), ("urn_0", 6.4, 0.6, 0)], braziers=False),
        R("R6a", "Combat", 22, 64, 14, 12, pillars=[(x, y, "pillar_0") for x in (3.5, 10.5) for y in (3.0, 9.0)],
          big=("floor_big_2x2", 7, 6), decor=[("sarcophagus_0", 1.2, 6.0, 0), ("urn_1", 0.6, 11.4, 0), ("rubble_0", 12.0, 1.5, 0)]),
        R("R6b", "Combat", 52, 64, 13, 12, cut=[(9, 8, 4, 4)], pillars=[(3.5, 3.5, "pillar_2"), (8.5, 3.5, "pillar_1"), (3.5, 8.5, "pillar_1")],
          decor=[("statue_sphinx", 11.5, 3.5, 0), ("urn_0", 0.6, 11.4, 0), ("sand_1", 6.0, 10.6, 0)]),
        R("R7", "Choice", 39, 80, 11, 11, water=[(2, 2, 7, 1, "x"), (2, 8, 7, 1, "x"), (2, 3, 1, 5, "y"), (8, 3, 1, 5, "y")],
          bridges=[(2, 4, 1, 3), (8, 4, 1, 3), (4, 8, 3, 1)],
          decor=[("statue_jackal", 0.8, 0.8, -135), ("statue_jackal", 10.2, 0.8, 135), ("urn_1", 0.6, 10.4, 0), ("urn_1", 10.4, 10.4, 0)],
          braziers=False),
        R("Boss", "Boss", 35, 96, 18, 18, water=[(0, 16, 18, 2, "x")],
          pillars=[(3.5, 4.5, "pillar_1"), (14.5, 4.5, "pillar_1"), (3.5, 10.5, "pillar_1"), (14.5, 10.5, "pillar_1")],
          decor=[("boss_dais", 9.0, 13.5, 180), ("statue_jackal", 4.5, 14.2, 180), ("statue_jackal", 13.5, 14.2, 180),
                 ("brazier_1", 1.5, 1.5, 0), ("brazier_1", 16.5, 1.5, 0), ("brazier_1", 1.5, 14.5, 0), ("brazier_1", 16.5, 14.5, 0),
                 ("obelisk_0", 1.0, 8.0, 0), ("obelisk_0", 17.0, 8.0, 0)],
          big=[("floor_big_4x4", 9, 8), ("floor_big_2x2", 4, 8), ("floor_big_2x2", 14, 8)], braziers=False, nmobs=10),
    ]
    corridors = [
        C("C1", "R0", "R1", 3, [(12, 6), (16, 6)]),
        C("C2", "R1", "R2", 3, [(30, 6), (35, 6)], alcoves=[(2, [(32, 6), (32, 11)], [("statue_jackal", 32.5, 10.5, 180)])]),
        C("C3", "R2", "R3", 3, [(43, 13), (43, 17)]),
        C("C4", "R3", "F1", 3, [(44, 26), (44, 30)]),
        C("C5a", "F1", "R4a", 3, [(40, 34), (36, 34)]),
        C("C5b", "F1", "R4b", 3, [(48, 34), (52, 34)]),
        C("C6a", "R4a", "R5", 3, [(28, 42), (28, 52), (35, 52)], alcoves=[(2, [(28, 46), (23, 46)], [("obelisk_0", 23.5, 46.0, 0)])]),
        C("C6b", "R4b", "R5", 3, [(60, 42), (60, 52), (53, 52)], alcoves=[(2, [(60, 46), (65, 46)], [("sarcophagus_1", 64.5, 45.5, 90)])]),
        C("C7", "R5", "F2", 3, [(44, 61), (44, 65)]),
        C("C8a", "F2", "R6a", 3, [(40, 69), (36, 69)]),
        C("C8b", "F2", "R6b", 3, [(48, 69), (51, 69)]),
        C("C9a", "R6a", "R7", 3, [(29, 76), (29, 85), (38, 85)]),
        C("C9b", "R6b", "R7", 3, [(58, 76), (58, 85), (50, 85)]),
        C("C10", "R7", "Boss", 3, [(44, 91), (44, 95)],
          alcoves=[(2, [(44, 93), (40, 93)], [("brazier_0", 40.5, 93.0, 0)]), (2, [(45, 93), (49, 93)], [("brazier_0", 48.5, 93.0, 0)])]),
    ]
    return dict(id="Asphodel_C", rooms=rooms, corridors=corridors, seed=307)


LAYOUTS = [layout_a, layout_b, layout_c]


# ====================================================================== the assembler, with the Styx
class AsphPlan(NL.Plan):
    def water_cells(self):
        self.water, self.bridge, self.water_axis = set(), set(), {}
        for r in self.spec["rooms"]:
            x0, y0, w, h = r["rect"]
            area = self.area_cells[r["id"]]
            for (lx, ly, ww, hh, axis) in r.get("water", []):
                for i in range(x0 + lx, x0 + lx + ww):
                    for j in range(y0 + ly, y0 + ly + hh):
                        if (i, j) in area:
                            self.water.add((i, j))
                            self.water_axis[(i, j)] = axis
                        else:
                            self.warn.append(f"{r['id']}: water cell {(i, j)} outside the room")
            for (lx, ly, ww, hh) in r.get("bridges", []):
                for i in range(x0 + lx, x0 + lx + ww):
                    for j in range(y0 + ly, y0 + ly + hh):
                        if (i, j) in self.water:
                            self.bridge.add((i, j))
                        else:
                            self.warn.append(f"{r['id']}: bridge cell {(i, j)} not over water")

    def place_water(self):
        W, B = self.water, self.bridge
        for c in sorted(W):
            x, y = m(c[0] + 0.5), m(c[1] + 0.5)
            axis = self.water_axis[c]
            yaw = self.rnd.choice((0.0, 180.0)) if axis == "x" else self.rnd.choice((90.0, 270.0))
            self.pieces.append(("water_0", x, y, 0.0, yaw, 1.0))
            for s, (di, dj) in N4.items():
                if (c[0] + di, c[1] + dj) not in W:
                    self.pieces.append(("water_bank_0", x, y, 0.0, BANK_YAW[s] % 360, 1.0))
            if c in B:
                i, j = c
                if axis == "x":                       # the bridge spans north-south, balustrades east / west
                    if (i + 1, j) not in B:
                        self.pieces.append(("bridge_0", x, y, 0.0, 0.0, 1.0))
                    elif (i - 1, j) not in B:
                        self.pieces.append(("bridge_0", x, y, 0.0, 180.0, 1.0))
                    else:
                        self.pieces.append(("bridge_1", x, y, 0.0, 0.0, 1.0))
                else:                                 # spans east-west, balustrades north / south
                    if (i, j + 1) not in B:
                        self.pieces.append(("bridge_0", x, y, 0.0, 90.0, 1.0))
                    elif (i, j - 1) not in B:
                        self.pieces.append(("bridge_0", x, y, 0.0, 270.0, 1.0))
                    else:
                        self.pieces.append(("bridge_1", x, y, 0.0, 90.0, 1.0))
        river = W - B
        self.pit |= river
        self.blocked |= river
        for (i0, j0, i1, j1) in NL.greedy_rects(river):
            x0, y0, x1, y1 = m(i0), m(j0), m(i1 + 1), m(j1 + 1)
            self.cols.append(((x0 + x1) / 2, (y0 + y1) / 2, WATER_COL_H / 2, x1 - x0, y1 - y0, WATER_COL_H, 0.0))

    # the Necropolis floor_tiles, with the river cells left to place_water
    def floor_tiles(self):
        self.water_cells()
        self.place_water()
        covered = set(self.water)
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
                pid = self.rnd.choices(("floor_0", "floor_1", "floor_2", "floor_3"), (50, 34, 14, 2))[0]
            self.pieces.append((pid, m(c[0] + 0.5), m(c[1] + 0.5), 0.0, self.rnd.choice((0, 90, 180, 270)), 1.0))

    def room_furniture(self):
        super().room_furniture()
        # props standing on the river
        for (pid, x, y, z, yaw, s) in self.pieces:
            if pid in ("water_0", "water_bank_0", "bridge_0", "bridge_1") or self.meta[pid]["kind"] in ("floor", "wall", "wall_low", "glow"):
                continue
            c = (int(x // CELL), int(y // CELL))
            if c in self.water:
                self.warn.append(f"{pid} at {c} stands in the Styx")


def assemble(spec, meta):
    return AsphPlan(spec, meta).build()
