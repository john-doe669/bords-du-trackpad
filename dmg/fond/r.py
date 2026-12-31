from playwright.sync_api import sync_playwright
from PIL import Image
import os
os.chdir(os.path.dirname(os.path.abspath(__file__)))
with sync_playwright() as p:
    b=p.chromium.launch(executable_path='/usr/bin/google-chrome',args=['--no-sandbox'])
    for k in (1,2):
        g=b.new_page(viewport={'width':640,'height':560},device_scale_factor=k); g.goto('file://'+os.path.abspath('fond.html')); g.wait_for_timeout(200); g.screenshot(path=f'f{k}.png')
        if k==2: # aperçu de la fenêtre telle que le Finder la montrera
            g.evaluate('''()=>{const a=(x,s,t,c)=>{document.body.insertAdjacentHTML('beforeend',`<div style="position:absolute;left:${x-80}px;top:122px;width:160px;text-align:center;font:13px Inter;color:${c}">${s}<br>${t}</div>`)};a(160,'<img src="../icone.png" width=112 height=112>','Bords du trackpad','#000');a(480,'<div style="width:112px;height:92px;margin:10px auto;border-radius:12px;background:#7cc4f5"></div>','Applications','#fff')}'''); g.wait_for_timeout(300); g.screenshot(path='apercu.png',clip={'x':0,'y':0,'width':640,'height':400})
    b.close()
a,c=[Image.open(f'f{k}.png').convert('RGB') for k in (1,2)]
c.encoderinfo={'dpi':(144,144),'compression':'tiff_lzw'}
a.save('fond.tiff',save_all=True,append_images=[c],compression='tiff_lzw',dpi=(72,72))
