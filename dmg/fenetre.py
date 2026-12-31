# Écrit .DS_Store : taille de la fenêtre, place des icônes, image de fond.
import sys,struct,datetime,os
sys.path.insert(0,os.path.join(os.path.dirname(os.path.abspath(__file__)),'outils/py'))
from ds_store import DSStore
from mac_alias import Alias
from mac_alias.alias import TargetInfo,VolumeInfo,ALIAS_KIND_FILE,ALIAS_FIXED_DISK
V='Bords du trackpad'; b=open('v.hfs','rb').read(); h=b[1024:1536]; assert h[:2] in (b'H+',b'HX')
ep=datetime.datetime(1904,1,1,tzinfo=datetime.timezone.utc); d=lambda s: ep+datetime.timedelta(seconds=s)
cree=struct.unpack('>I',h[16:20])[0]
n='.fond.tiff'; cle=struct.pack('>IH',2,len(n))+n.encode('utf-16-be'); r=[]; i=b.find(cle)
while i>=0:
    p=i+len(cle)
    if struct.unpack('>H',b[p:p+2])[0]==2: r.append(struct.unpack('>2I',b[p+8:p+16]))
    i=b.find(cle,i+1)
assert len(set(r))==1,r; cnid,fc=r[0]
t=TargetInfo(ALIAS_KIND_FILE,n.encode(),2,cnid,d(fc),b'\0'*4,b'\0'*4); t.folder_name=V.encode(); t.posix_path=b'/'+n.encode(); t.carbon_path=(V+':'+n).encode(); t.cnid_path=[]
v=VolumeInfo(V.encode(),d(cree),b'H+',ALIAS_FIXED_DISK,0,b'\0\0'); v.posix_path=('/Volumes/'+V).encode()
al=Alias(); al.target=t; al.volume=v; al=al.to_bytes(); print(Alias.from_bytes(al),cnid,d(cree))
if os.path.exists('DS_Store'): os.remove('DS_Store')
with DSStore.open('DS_Store','w+') as s:
    s['.']['vSrn']=('long',1)
    s['.']['bwsp']={'ShowStatusBar':False,'ShowPathbar':False,'ShowTabView':False,'ShowToolbar':False,'ShowSidebar':False,'ContainerShowSidebar':False,'PreviewPaneVisibility':False,'SidebarWidth':0,'WindowBounds':'{{200, 160}, {640, 428}}'}
    s['.']['icvp']={'viewOptionsVersion':1,'backgroundType':2,'backgroundImageAlias':al,'backgroundColorRed':.29,'backgroundColorGreen':.463,'backgroundColorBlue':.659,'gridOffsetX':0.0,'gridOffsetY':0.0,'gridSpacing':100.0,'arrangeBy':'none','showIconPreview':True,'showItemInfo':False,'labelOnBottom':True,'textSize':13.0,'iconSize':112.0,'scrollPositionX':0.0,'scrollPositionY':0.0}
    s['.']['icvl']=('type',b'icnv')
    s['Bords du trackpad.app']['Iloc']=(160,178); s['Applications']['Iloc']=(480,178)
with DSStore.open('DS_Store','r') as s: print([(e.filename,e.code) for e in s])
