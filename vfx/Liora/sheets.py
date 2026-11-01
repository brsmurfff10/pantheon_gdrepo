from PIL import Image
import glob, os
os.chdir(r"C:\Users\lucas\ArenaVFX\Liora\closeups")
for cam in ("VenomDart","MendingFlask","Petrify","Tumble"):
    files = sorted(glob.glob(f"Cam_{cam}_*.png"))
    sheet = Image.new("RGB", (960*2, 540*2))
    for i, f in enumerate(files[:4]):
        sheet.paste(Image.open(f), ((i%2)*960, (i//2)*540))
    sheet.save(f"sheet_{cam}.png")
