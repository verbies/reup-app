# Icons are never shown above ~200px on the phone, so keep the catalog small.
from PIL import Image;import glob
for f in glob.glob('Reup/Assets.xcassets/Icon-*/icon.png'):
    Image.open(f).convert('RGB').resize((512,512),1).resize((1024,1024),3).save(f,'PNG',optimize=True)
for f in glob.glob('icons/*.png')+glob.glob('ReupLive/Assets.xcassets/icon-*/i.png'):
    Image.open(f).convert('RGB').save(f,'PNG',optimize=True)
