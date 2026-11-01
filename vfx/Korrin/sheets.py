"""Tiles each station's close-ups (closeups/Cam_<Station>_*.png) into closeups/sheet_<Station>.png."""
import glob
import os

from PIL import Image

os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), "closeups"))
for cam in ("EmberJab", "SearingHaymaker", "BlazeRush", "KindlingGuard", "CinderChain", "Eruption"):
    files = sorted(glob.glob(f"Cam_{cam}_*.png"))
    sheet = Image.new("RGB", (960 * 2, 540 * 2))
    for i, f in enumerate(files[:4]):
        sheet.paste(Image.open(f), ((i % 2) * 960, (i // 2) * 540))
    sheet.save(f"sheet_{cam}.png")
