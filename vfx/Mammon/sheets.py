"""Tiles each station's close-ups (closeups/Cam_<Station>_*.png) four to a sheet:
closeups/sheet_<Station>_<n>.png."""
import glob
import os

from PIL import Image

os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), "closeups"))
for cam in ("Cleave", "PotionThrow", "Dash", "GoldenForm", "OilSlick", "FlameBurst", "Game"):
    files = sorted(glob.glob(f"Cam_{cam}_*.png"))
    for n in range(0, len(files), 4):
        sheet = Image.new("RGB", (960 * 2, 540 * 2))
        for i, f in enumerate(files[n:n + 4]):
            sheet.paste(Image.open(f).convert("RGB").resize((960, 540)), ((i % 2) * 960, (i // 2) * 540))
        sheet.save(f"sheet_{cam}_{n // 4 + 1}.png")
