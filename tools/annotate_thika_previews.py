"""Add visible source attribution to generated human-review previews only."""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

root = Path(__file__).resolve().parents[1]
font = ImageFont.truetype(str(root / 'gis/fonts/DejaVuSans.ttf'), 15)
for name in ('thika-overview.png', 'thika-z17-tiles.png'):
    path = root / 'gis/previews' / name
    with Image.open(path) as image:
        draw = ImageDraw.Draw(image)
        draw.rectangle((0, image.height - 28, image.width, image.height), fill='white')
        draw.text((10, image.height - 23),
                  '© OpenStreetMap contributors | https://www.openstreetmap.org/copyright | Limited Thika extract',
                  font=font, fill='#283d38')
        image.save(path)
