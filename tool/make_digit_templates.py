"""Extract normalized numeral features from open DejaVu/STIX typefaces for local Jianpu OMR."""
from pathlib import Path
import json
from PIL import Image,ImageDraw,ImageFont
import sys
import matplotlib

fonts = Path(matplotlib.get_data_path())/'fonts/ttf'
atlas = Path(__file__).resolve().parents[1]/'assets/digits.json'
# Preserve the supplemental clean-print stencils shipped with the original reader.
clean = [r for r in json.loads(atlas.read_text()) if len(r)>3 and r[3]=='clean'] if atlas.exists() else []
values = []
sources = [fonts/(f+'.ttf') for f in ('DejaVuSans','DejaVuSans-Bold','DejaVuSerif','DejaVuSerif-Bold',
                                       'DejaVuSansMono','STIXGeneral','STIXGeneralBol')]
sources += [Path(f) for f in sys.argv[1:]]
for source in sources:
    if not source.exists(): continue
    for digit in [*range(10), *"ABCDEFG", "#", "♭", "♮"]:
        for size in (27,40,62):
            font = ImageFont.truetype(str(source), size)
            canvas = Image.new('L',(110,110))
            ImageDraw.Draw(canvas).text((12,0),str(digit),font=font,fill=255)
            canvas = canvas.point(lambda v: 255 if v>=90 else 0)
            cropped = canvas.crop(canvas.getbbox())
            small = cropped.resize((16,24),Image.Resampling.NEAREST)
            values.append([digit,round(cropped.width/cropped.height,4),
                           ''.join('1' if p>=119 else '0' for p in small.getdata())] +
                          (['rest-count'] if digit in (8,9) else []))
atlas.write_text(json.dumps(values+clean,separators=(',',':')))
