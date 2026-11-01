"""Converts the Roblox data modules (AbilityDefinitions, ChampionDefinitions) into JSON for the Godot port.

Usage: python defs_to_json.py <roblox/src> <pantheon/data>

Values: Color3.fromRGB(r, g, b) -> [r, g, b] (0-255); Vector2.new(x, y) -> [x, y]; T.X, CombatTypes.*.X -> "X".
Keys stay as in Luau (PascalCase) so ported code reads the same fields. Arrays stay arrays.
AbilityDefinitions' DEFAULTS are applied and every definition gets its Id, as the module does at load.
"""

import json
import math
import os
import re
import sys

TOKEN = re.compile(r"""
    (?P<ws>\s+|--\[\[.*?\]\]|--[^\n]*)
  | (?P<str>"(?:[^"\\]|\\.)*")
  | (?P<num>\d+\.\d*|\d*\.\d+|\d+)
  | (?P<name>[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)*)
  | (?P<sym>[{}=,;()\[\]*+\-/])
""", re.S | re.X)


def tokenize(text):
    pos, out = 0, []
    while pos < len(text):
        m = TOKEN.match(text, pos)
        if not m:
            raise SyntaxError(f"bad token at {pos}: {text[pos:pos + 40]!r}")
        pos = m.end()
        kind = m.lastgroup
        if kind == "ws":
            continue
        out.append((kind, m.group(kind)))
    return out


class Parser:
    def __init__(self, tokens, env):
        self.t, self.i, self.env = tokens, 0, env

    def peek(self, k=0):
        return self.t[self.i + k] if self.i + k < len(self.t) else (None, None)

    def take(self, value=None):
        tok = self.t[self.i]
        if value is not None and tok[1] != value:
            raise SyntaxError(f"expected {value}, got {tok}")
        self.i += 1
        return tok

    def expr(self):
        value = self.term()
        while self.peek()[1] in ("+", "-"):
            op = self.take()[1]
            rhs = self.term()
            value = value + rhs if op == "+" else value - rhs
        return value

    def term(self):
        value = self.unary()
        while self.peek()[1] in ("*", "/"):
            op = self.take()[1]
            rhs = self.unary()
            if isinstance(value, list):
                value = [v * rhs if op == "*" else v / rhs for v in value]
            else:
                value = value * rhs if op == "*" else value / rhs
        return value

    def unary(self):
        if self.peek()[1] == "-":
            self.take()
            return -self.unary()
        return self.atom()

    def atom(self):
        kind, value = self.peek()
        if value == "{":
            return self.table()
        if value == "(":
            self.take("(")
            v = self.expr()
            self.take(")")
            return v
        if kind == "str":
            self.take()
            return json.loads(value)
        if kind == "num":
            self.take()
            f = float(value)
            return int(f) if f.is_integer() and "." not in value else f
        if kind == "name":
            self.take()
            if value in ("true", "false"):
                return value == "true"
            if value == "nil":
                return None
            if value == "math.pi":
                return math.pi
            if self.peek()[1] == "(":
                self.take("(")
                args = []
                while self.peek()[1] != ")":
                    args.append(self.expr())
                    if self.peek()[1] == ",":
                        self.take()
                self.take(")")
                if value == "Color3.fromRGB":
                    return [int(a) for a in args]
                if value == "Vector2.new":
                    return [float(a) for a in args]
                if value in self.env:
                    return self.env[value](*args)
                raise SyntaxError(f"unknown call {value}")
            if value == "Vector2.zero":
                return [0.0, 0.0]
            for prefix in ("T.", "CombatTypes.Targeting.", "CombatTypes.Status.", "CombatTypes.DamageType.", "CombatTypes.Delivery."):
                if value.startswith(prefix):
                    return value[len(prefix):]
            raise SyntaxError(f"unknown name {value}")
        raise SyntaxError(f"unexpected {kind} {value}")

    def table(self):
        self.take("{")
        keyed, items = {}, []
        while self.peek()[1] != "}":
            kind, value = self.peek()
            if kind == "name" and self.peek(1)[1] == "=":
                self.take()
                self.take("=")
                keyed[value] = self.expr()
            elif value == "[":
                self.take("[")
                key = self.expr()
                self.take("]")
                self.take("=")
                keyed[str(key)] = self.expr()
            else:
                items.append(self.expr())
            if self.peek()[1] in (",", ";"):
                self.take()
        self.take("}")
        if keyed and items:
            raise SyntaxError("mixed table")
        return keyed if keyed or not items else items


def barrage_strikes():
    strikes = []
    ring_count, laps, gap = 6, 3, 0.25
    for i in range(ring_count * laps):
        angle = i / ring_count * math.pi * 2
        strikes.append({"Offset": [math.cos(angle) * 0.62, math.sin(angle) * 0.62], "Delay": i * gap})
    strikes.append({"Offset": [0.0, 0.0], "Delay": 5 - 0.55})
    return strikes


def table_after(text, marker):
    start = text.index(marker) + len(marker)
    brace = text.index("{", start)
    depth, i = 0, brace
    in_str = False
    while True:
        c = text[i]
        if c == '"' and text[i - 1] != "\\":
            in_str = not in_str
        elif not in_str and text.startswith("--", i):
            i = text.index("\n", i)
            continue
        elif not in_str and c == "{":
            depth += 1
        elif not in_str and c == "}":
            depth -= 1
            if depth == 0:
                return text[brace:i + 1]
        i += 1


def parse(text, env=None):
    return Parser(tokenize(text), env or {}).expr()


def main():
    src, out = sys.argv[1], sys.argv[2]
    shared = os.path.join(src, "ReplicatedStorage", "Shared")
    os.makedirs(out, exist_ok=True)

    text = open(os.path.join(shared, "AbilityDefinitions.module.lua"), encoding="utf-8").read()
    defaults = parse(table_after(text, "local DEFAULTS ="))
    definitions = parse(table_after(text, "local definitions ="), {"barrageStrikes": barrage_strikes})
    for ability_id, definition in definitions.items():
        definition["Id"] = ability_id
        for key, value in defaults.items():
            definition.setdefault(key, value)

    text = open(os.path.join(shared, "ChampionDefinitions.module.lua"), encoding="utf-8").read()
    champions = parse(table_after(text, "local champions ="))
    for champion_id, champion in champions.items():
        champion["Id"] = champion_id
        champion.setdefault("Playable", True)
        for slot, ability_id in champion["Abilities"].items():
            assert ability_id in definitions, f"{champion_id}.{slot} -> unknown {ability_id}"

    for name, data in (("abilities.json", definitions), ("champions.json", champions)):
        with open(os.path.join(out, name), "w", encoding="utf-8", newline="\n") as f:
            json.dump(data, f, indent="\t", ensure_ascii=False)
    print(f"{len(definitions)} abilities, {len(champions)} champions -> {out}")


if __name__ == "__main__":
    main()
