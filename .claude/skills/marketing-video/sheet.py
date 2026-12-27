import sys,glob
from PIL import Image,ImageDraw
f=sorted(glob.glob('st/*.jpg')) if len(sys.argv)<2 else ['st/%s.jpg'%a.rjust(5,'0') for a in sys.argv[1:]]
w=960;s=Image.new('RGB',(w*2,540*(-(-len(f)//2))))
for i,p in enumerate(f):
    m=Image.open(p).resize((w,540));ImageDraw.Draw(m).text((8,8),p[3:-4],fill='yellow');s.paste(m,((i%2)*w,i//2*540))
s.save('sheet.jpg',quality=90)
