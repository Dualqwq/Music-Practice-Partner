"""Rasterize the application's own two-string mark for the native launchers."""
from pathlib import Path
from PIL import Image, ImageDraw

root=Path(__file__).resolve().parents[1]
canvas=Image.new('RGBA',(512,512),(0,0,0,0))
draw=ImageDraw.Draw(canvas)
draw.rounded_rectangle((12,12,500,500),radius=130,fill='#AC482E')
for x1,y1,x2,y2 in [(16,8,13,28),(22,9,19,29),(7,25,32,16),(12,30,20,33),(20,33,24,27)]:
    a,b,c,d=[round(v*12.2+12) for v in (x1,y1,x2,y2)]
    draw.line((a,b,c,d),fill='#FFF2D9',width=27)
    for x,y in ((a,b),(c,d)):
        draw.ellipse((x-13,y-13,x+13,y+13),fill='#FFF2D9')
for scale,size in [('mdpi',48),('hdpi',72),('xhdpi',96),('xxhdpi',144),('xxxhdpi',192)]:
    canvas.resize((size,size),Image.Resampling.LANCZOS).save(root/f'android/app/src/main/res/mipmap-{scale}/ic_launcher.png')
canvas.save(root/'windows/runner/resources/app_icon.ico',sizes=[(16,16),(24,24),(32,32),(48,48),(64,64),(128,128),(256,256)])
