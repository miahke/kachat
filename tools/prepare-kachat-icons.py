#!/usr/bin/env python3
"""Render the single bold cat-terminal vector as all Android icon layers."""
from pathlib import Path
import argparse, re, subprocess, tempfile, xml.etree.ElementTree as ET
from PIL import Image, ImageDraw, ImageFont

root = Path(__file__).resolve().parents[1]
source = root / 'flutter/assets/branding/kachat-launcher.svg'
images = root / 'flutter/assets/images'
res = root / 'flutter/android/app/src/main/res'
background = '#07382B'
svg = source.read_text()
path = ET.parse(source).getroot().find('{http://www.w3.org/2000/svg}path').attrib['d']
# Android adaptive icons use an inner 72dp viewport within a 108dp layer.
# The monochrome layer is the exact same opaque silhouette with transparent
# cutouts, not a luminance-derived or inverted image.
with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    def render(text, name):
        src = tmp / f'{name}.svg'
        src.write_text(text.replace('width="108" height="108"', 'width="1024" height="1024"', 1))
        out = tmp / f'{name}.png'
        if __import__('shutil').which('rsvg-convert'):
            subprocess.run(['rsvg-convert', str(src), '-o', str(out)], check=True)
        else:
            import cairosvg
            cairosvg.svg2png(url=str(src), write_to=str(out))
        return Image.open(out).convert('RGBA')
    foreground = render(svg, 'foreground')
    mono = render(svg.replace('#53FFAA', '#FFFFFF'), 'monochrome')
    # Normal app icon / QR has the same 72dp viewport (no extra adaptive margin).
    off = round(1024 / 6)
    crop = foreground.crop((off, off, 1024-off, 1024-off)).resize((1024, 1024), Image.Resampling.LANCZOS)
    color = Image.new('RGBA', (1024, 1024), background)
    color.alpha_composite(crop)
    color.save(images / 'kachat-icon.png')
    foreground.save(images / 'kachat-foreground.png')
    mono.save(images / 'kachat-monochrome.png')

for density, scale in [('mdpi', 1), ('hdpi', 1.5), ('xhdpi', 2), ('xxhdpi', 3), ('xxxhdpi', 4)]:
    mip = res / f'mipmap-{density}'
    draw = res / f'drawable-{density}'
    color.resize((round(48*scale),)*2, Image.Resampling.LANCZOS).save(mip / 'ic_launcher.png')
    foreground.resize((round(108*scale),)*2, Image.Resampling.LANCZOS).save(draw / 'ic_launcher_foreground.png')
    mono.resize((round(108*scale),)*2, Image.Resampling.LANCZOS).save(draw / 'ic_launcher_monochrome.png')

def vector(fill):
    return f'''<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp" android:height="108dp"
    android:viewportWidth="108" android:viewportHeight="108">
    <path android:fillColor="{fill}" android:fillType="evenOdd" android:pathData="{path}" />
</vector>
'''
(res / 'drawable/ic_launcher_glyph.xml').write_text(vector('#53FFAA'))
(res / 'drawable/ic_launcher_themed_glyph.xml').write_text(vector('#FFFFFF'))
for api in (26, 33):
    text = '''<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@drawable/ic_launcher_glyph" />
'''
    if api == 33:
        text += '    <monochrome android:drawable="@drawable/ic_launcher_themed_glyph" />\n'
    (res / f'mipmap-anydpi-v{api}/ic_launcher.xml').write_text(text + '</adaptive-icon>\n')
colors = res / 'values/colors.xml'
colors.write_text(re.sub(r'(<color name="ic_launcher_background">)#[0-9a-fA-F]{6}', rf'\g<1>{background}', colors.read_text()))
parser = argparse.ArgumentParser()
parser.add_argument('--preview-dir', type=Path, default=root / 'build/branding')
out = parser.parse_args().preview_dir
out.mkdir(parents=True, exist_ok=True)
# Preview the same viewport and shape as a round launcher, including wallpaper tints.
alpha = mono.getchannel('A')
def preview(bg, fg):
    canvas = Image.new('RGBA', mono.size, bg)
    layer = Image.new('RGBA', mono.size, fg)
    layer.putalpha(alpha)
    canvas.alpha_composite(layer)
    off = round(1024 / 6)
    canvas = canvas.crop((off, off, 1024-off, 1024-off)).resize((256,256), Image.Resampling.LANCZOS)
    mask = Image.new('L', (256,256), 0)
    ImageDraw.Draw(mask).ellipse((0,0,255,255), fill=255)
    canvas.putalpha(mask)
    return canvas
sheet = Image.new('RGB', (1030, 360), '#13251f')
draw = ImageDraw.Draw(sheet)
font = ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf', 20)
for x,(label,bg,fg) in zip((34,367,700), [('Standard', background, '#53FFAA'), ('Light theme', '#DEF3DD', '#204A37'), ('Dark theme', '#263A53', '#BAD9FA')]):
    icon = preview(bg,fg)
    sheet.paste(icon,(x,32),icon)
    draw.text((x,305),label,fill='#D6E6DD',font=font)
    tiny=icon.resize((48,48),Image.Resampling.LANCZOS)
    sheet.paste(tiny,(x+259,125),tiny)
sheet.save(out / 'kachat-themed-preview.png')
print('Prepared matching vector foreground, solid monochrome silhouette and legacy icons.')
