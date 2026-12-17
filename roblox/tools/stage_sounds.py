"""Stage Pantheon's curated sound set from Myth's audio library.

Copies (never modifies) a curated set of Myth's .ogg files from
myth_gamedev/myth-arpg/assets/audio into roblox/assets/sounds/<category>/<name>.ogg, processed with ffmpeg
when it is available:
  * one-shots: leading silence trimmed, capped at a max length with a short fade-out, mono (positional
    sounds spatialise properly only in mono), RMS-levelled with a peak ceiling;
  * loops (music / ambience): kept whole and stereo, only levelled (no trimming, so the loop point holds).
Without ffmpeg the files are copied as they are.
Writes roblox/assets/sounds/manifest.json: name, file, source, category, volume, looped, max length.

The registry the game reads is ReplicatedStorage/Shared/Sounds.lua (its names match this list). After the
upload, run tools/fill_sound_ids.py with the {name: assetId} JSON to put the ids into Sounds.lua.

Usage: python roblox/tools/stage_sounds.py [--myth <path to myth-arpg/assets/audio>] [--copy-only]
"""

from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]  # roblox/
OUT = ROOT / "assets" / "sounds"
DEFAULT_MYTH = Path(__file__).resolve().parents[3] / "myth_gamedev" / "myth-arpg" / "assets" / "audio"

# name, category, source (relative to myth-arpg/assets/audio), max seconds (0 = whole), looped, volume
# (the suggested Roblox Sound.Volume; Sounds.lua carries the same value), note.
SOUNDS: list[tuple[str, str, str, float, bool, float, str]] = [
    # UI
    ("ui_hover", "ui", "sfx/button_hover.ogg", 0.5, False, 0.35, "every button hover (Myth: all buttons)"),
    ("ui_click", "ui", "sfx/button_pressed.ogg", 1.2, False, 0.5, "button press (Myth: menu select)"),
    ("ui_aspect", "ui", "sfx/aspect_chosen.ogg", 3.0, False, 0.6, "Aspect (boon) picked (Myth: aspect selected)"),
    ("ui_purchase", "ui", "sfx/coin.ogg", 1.0, False, 0.6, "shop purchase / Altar buy (Myth: vendor buy)"),
    # combat
    ("hit", "combat", "sfx/bosses/theokoles/theokoles_basic__hit.ogg", 0.45, False, 0.45, "your hit lands"),
    ("hit_big", "combat", "sfx/bosses/zodd/zodd_energy_hit.ogg", 0.9, False, 0.6, "big hit (>= 25% max health)"),
    ("kill", "combat", "sfx/bosses/vassago/vassago_reflection_shatter.ogg", 0.9, False, 0.45, "you got the kill"),
    ("player_hurt", "combat", "sfx/bosses/cain/cain_basic__hit.ogg", 0.5, False, 0.55, "you take damage"),
    ("heal", "combat", "sfx/bosses/pluto/pluto_harvest_restore.ogg", 1.6, False, 0.45, "you are healed"),
    ("shield", "combat", "sfx/bosses/zodd/zodd_parry_clash.ogg", 0.8, False, 0.5, "shield / counter cast, shield absorbs"),
    ("downed", "combat", "sfx/death.ogg", 4.0, False, 0.6, "you are downed / die (Myth: death whoosh); defeat reuses it"),
    ("revive", "combat", "sfx/extract_success.ogg", 3.5, False, 0.55, "revived (Myth: extract success pad)"),
    # mobs (realm 1): hurt / death per mob, attacks shared by kind
    ("mob_sand_wraith_hurt", "mobs", "sfx/mobs/sand_wraith_hurt.ogg", 0, False, 0.45, ""),
    ("mob_sand_wraith_death", "mobs", "sfx/mobs/sand_wraith_death.ogg", 0, False, 0.6, ""),
    ("mob_anubite_jackal_hurt", "mobs", "sfx/mobs/anubite_jackal_hurt.ogg", 0, False, 0.45, ""),
    ("mob_anubite_jackal_death", "mobs", "sfx/mobs/anubite_jackal_death.ogg", 0, False, 0.6, ""),
    ("mob_mummified_priest_hurt", "mobs", "sfx/mobs/mummified_priest_hurt.ogg", 0, False, 0.45, ""),
    ("mob_mummified_priest_death", "mobs", "sfx/mobs/mummified_priest_death.ogg", 0, False, 0.6, ""),
    ("mob_ammit_hound_hurt", "mobs", "sfx/mobs/ammit_hound_hurt.ogg", 0, False, 0.45, ""),
    ("mob_ammit_hound_death", "mobs", "sfx/mobs/ammit_hound_death.ogg", 0, False, 0.6, ""),
    ("mob_serpopard_hurt", "mobs", "sfx/mobs/serpopard_hurt.ogg", 0, False, 0.45, ""),
    ("mob_serpopard_death", "mobs", "sfx/mobs/serpopard_death.ogg", 0, False, 0.6, ""),
    ("mob_golem_hurt", "mobs", "sfx/mobs/golem_hurt.ogg", 0, False, 0.5, ""),
    ("mob_golem_death", "mobs", "sfx/mobs/golem_death.ogg", 0, False, 0.7, ""),
    ("mob_golem_roar", "mobs", "sfx/mobs/golem_aggro.ogg", 0, False, 0.7, "golem aggro: elite spawn, boss phase roar"),
    ("atk_slash", "mobs", "sfx/mobs/attacks/slash_v1.ogg", 1.0, False, 0.5, "sand wraith / priest melee"),
    ("atk_bite", "mobs", "sfx/mobs/attacks/bite_v1.ogg", 1.0, False, 0.5, "jackal / hound melee"),
    ("atk_claw", "mobs", "sfx/mobs/attacks/claw_v1.ogg", 1.0, False, 0.5, "serpopard melee"),
    ("atk_lunge", "mobs", "sfx/mobs/attacks/lunge_v1.ogg", 1.0, False, 0.55, "hound charge / serpopard lunge"),
    ("atk_orb", "mobs", "sfx/mobs/attacks/orb_launch_v1.ogg", 1.0, False, 0.5, "priest projectile"),
    ("atk_smash", "mobs", "sfx/mobs/attacks/smash_v1.ogg", 1.2, False, 0.55, "golem melee"),
    ("atk_slam", "mobs", "sfx/mobs/attacks/slam_v1.ogg", 1.6, False, 0.65, "golem slam"),
    ("boss_slam", "mobs", "sfx/boss_mammon_slam.ogg", 2.5, False, 0.8, "boss slam / shockwave (Myth: Mammon slam)"),
    # run flow
    ("room_clear", "run", "sfx/bosses/vassago/vassago_sigil_settle.ogg", 1.6, False, 0.6, "room cleared"),
    ("door", "run", "sfx/dungeon_floor_enter.ogg", 2.5, False, 0.55, "into the next room (Myth: entering floor)"),
    ("reward_spawn", "run", "sfx/chest_open.ogg", 0, False, 0.6, "room reward appears"),
    ("boon_pickup", "run", "sfx/pickup_jewelry.ogg", 0, False, 0.6, "Aspect orb / reward collected"),
    ("obol_pickup", "run", "sfx/pickup_drachma.ogg", 0, False, 0.5, "obols gained (Myth: pick up drachma)"),
    ("victory", "run", "sfx/extract_success.ogg", 9.0, False, 0.6, "realm won"),
    # ability casts, shared by element / type (Sounds.CastFor maps every ability onto one)
    ("cast_arcane", "casts", "sfx/mobs/attacks/orb_launch_v2.ogg", 1.0, False, 0.4, "Vex, Lyra"),
    ("cast_fire", "casts", "sfx/mobs/attacks/fire_launch_v1.ogg", 1.0, False, 0.4, "Korrin, Tamamo"),
    ("cast_frost", "casts", "sfx/mobs/attacks/cold_v1.ogg", 1.0, False, 0.4, "Skadi"),
    ("cast_lightning", "casts", "sfx/chain_lightning_cast.ogg", 1.0, False, 0.4, "Thessa"),
    ("cast_water", "casts", "sfx/bosses/leviathan/lev_water_bolt.ogg", 1.2, False, 0.4, "Maren"),
    ("cast_shadow", "casts", "sfx/bosses/chemoth/chemoth_bolt_cast.ogg", 1.0, False, 0.4, "Nyx"),
    ("cast_holy", "casts", "sfx/bosses/satan/satan_holy_beam_start.ogg", 1.5, False, 0.4, "Ostra"),
    ("cast_earth", "casts", "sfx/boss_mammon_slam_rock.ogg", 1.2, False, 0.45, "Bront, Khepri ground strikes"),
    ("cast_poison", "casts", "sfx/mobs/attacks/poison_v1.ogg", 1.0, False, 0.4, "Liora"),
    ("cast_gold", "casts", "sfx/boss_mammon_coin_shot.ogg", 1.0, False, 0.4, "Mammon, Plutus"),
    ("cast_swing", "casts", "sfx/mobs/attacks/swipe_light_v1.ogg", 0.8, False, 0.45, "light physical melee"),
    ("cast_swing_heavy", "casts", "sfx/mobs/attacks/swing_heavy_v1.ogg", 1.0, False, 0.5, "heavy physical melee"),
    ("cast_throw", "casts", "sfx/mobs/attacks/throw_v1.ogg", 0.8, False, 0.45, "physical projectiles"),
    ("cast_dash", "casts", "sfx/bosses/naamah/naamah_evade.ogg", 0.9, False, 0.4, "every dash / blink"),
    ("cast_buff", "casts", "sfx/bosses/zodd/zodd_energy_charge.ogg", 1.0, False, 0.4, "self buffs, ultimates"),
    # music / ambience (stereo, looped)
    ("music_menu", "music", "music/menu.ogg", 0, True, 0.35, "menu / lobby"),
    ("amb_dungeon", "music", "ambience/dungeon.ogg", 0, True, 0.4, "Trials bed (Myth: dungeon drone); room music falls back to it"),
]

RMS_TARGET = {"ui": -22.0, "music": -22.0}
RMS_DEFAULT = -19.0
PEAK_CEILING = -1.0


def ffmpeg_path() -> str | None:
    return shutil.which("ffmpeg")


def measure(ffmpeg: str, path: Path, filters: str) -> tuple[float, float]:
    """(mean_volume, max_volume) in dB of `path` after `filters`."""
    chain = f"{filters},volumedetect" if filters else "volumedetect"
    proc = subprocess.run(
        [ffmpeg, "-hide_banner", "-nostats", "-i", str(path), "-af", chain, "-f", "null", "-"],
        capture_output=True,
        text=True,
    )
    mean = re.search(r"mean_volume:\s*(-?[\d.]+) dB", proc.stderr)
    peak = re.search(r"max_volume:\s*(-?[\d.]+) dB", proc.stderr)
    return (float(mean.group(1)) if mean else -20.0, float(peak.group(1)) if peak else -1.0)


def duration(path: Path) -> float:
    probe = shutil.which("ffprobe")
    if not probe:
        return 0.0
    proc = subprocess.run(
        [probe, "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)],
        capture_output=True,
        text=True,
    )
    try:
        return float(proc.stdout.strip())
    except ValueError:
        return 0.0


def process(ffmpeg: str, src: Path, dst: Path, category: str, max_len: float, looped: bool) -> None:
    filters: list[str] = []
    if not looped:
        filters.append("silenceremove=start_periods=1:start_threshold=-45dB:start_silence=0.01")
        if max_len > 0:
            fade = min(0.25, max_len * 0.3)
            filters.append(f"atrim=0:{max_len}")
            filters.append(f"afade=t=out:st={max(max_len - fade, 0):.3f}:d={fade:.3f}")
    base = ",".join(filters)
    mean, peak = measure(ffmpeg, src, base)
    target = RMS_TARGET.get(category, RMS_DEFAULT)
    gain = min(target - mean, PEAK_CEILING - peak)
    chain = f"{base},volume={gain:.2f}dB" if base else f"volume={gain:.2f}dB"
    args = [ffmpeg, "-hide_banner", "-loglevel", "error", "-y", "-i", str(src), "-af", chain]
    if not looped:
        args += ["-ac", "1"]
    args += ["-ar", "44100", "-c:a", "libvorbis", "-q:a", "5", "-map_metadata", "-1", str(dst)]
    subprocess.run(args, check=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--myth", type=Path, default=DEFAULT_MYTH, help="myth-arpg/assets/audio")
    parser.add_argument("--copy-only", action="store_true", help="copy without ffmpeg processing")
    args = parser.parse_args()
    myth: Path = args.myth
    if not myth.is_dir():
        print(f"Myth audio folder not found: {myth}", file=sys.stderr)
        return 1
    ffmpeg = None if args.copy_only else ffmpeg_path()
    if not ffmpeg and not args.copy_only:
        print("ffmpeg not found: copying files unprocessed")
    names = [s[0] for s in SOUNDS]
    assert len(names) == len(set(names)), "duplicate sound names"

    manifest = []
    for name, category, rel, max_len, looped, volume, note in SOUNDS:
        src = myth / rel
        if not src.is_file():
            print(f"MISSING {rel}", file=sys.stderr)
            continue
        dst_dir = OUT / category
        dst_dir.mkdir(parents=True, exist_ok=True)
        dst = dst_dir / f"{name}.ogg"
        if ffmpeg:
            process(ffmpeg, src, dst, category, max_len, looped)
        else:
            shutil.copyfile(src, dst)
        manifest.append(
            {
                "name": name,
                "file": dst.relative_to(OUT).as_posix(),
                "source": "myth-arpg/assets/audio/" + rel,
                "category": category,
                "volume": volume,
                "looped": looped,
                "seconds": round(duration(dst), 3),
                "processed": bool(ffmpeg),
                "note": note,
            }
        )
        print(f"{name:30s} {category:7s} {manifest[-1]['seconds']:6.2f}s  <- {rel}")
    (OUT / "manifest.json").write_text(
        json.dumps({"count": len(manifest), "sounds": manifest}, indent=2) + "\n", encoding="utf-8"
    )
    print(f"{len(manifest)} sounds staged in {OUT}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
