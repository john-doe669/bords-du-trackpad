# Contrôle indépendant : chaque page de code et chaque ressource correspond à la signature.
import plistlib,hashlib,struct,sys,os
def sigs(p):
    b=open(p,'rb').read(); n=struct.unpack('>I',b[4:8])[0]
    for i in range(n):
        cpu,_,off,size,al=struct.unpack('>5I',b[8+20*i:28+20*i]); m=b[off:off+size]; assert off%(1<<al)==0
        nc=struct.unpack('<I',m[16:20])[0]; o=32; cs=None; le=None
        for _ in range(nc):
            c,s=struct.unpack('<2I',m[o:o+8])
            if c==0x1d: cs=struct.unpack('<2I',m[o+8:o+16])
            if c==0x19 and m[o+8:o+24].rstrip(b'\0')==b'__LINKEDIT': le=struct.unpack('<4Q',m[o+24:o+56])
            o+=s
        assert le[2]+le[3]==size,(le,size); assert le[2]+le[3]<=cs[0]+cs[1]+16384
        s=m[cs[0]:cs[0]+cs[1]]; mg,ln,cnt=struct.unpack('>3I',s[:12]); assert mg==0xfade0cc0
        bl={t:s[of:] for t,of in (struct.unpack('>2I',s[12+8*k:20+8*k]) for k in range(cnt))}
        cd=bl[0]; h=struct.unpack('>9I',cd[:36]); hashOff,idOff,nsp,ncode,lim=h[4],h[5],h[6],h[7],h[8]; hs,ht,_,pg=cd[36:40]
        H={1:hashlib.sha1,2:hashlib.sha256}[ht]
        assert lim==cs[0]
        for k in range(ncode): assert H(m[k<<pg:min(lim,(k+1)<<pg)]).digest()==cd[hashOff+k*hs:hashOff+(k+1)*hs],k
        yield hex(cpu),ht,ncode,cd[idOff:].split(b'\0')[0].decode(),{k:cd[hashOff-k*hs:hashOff-(k-1)*hs] for k in range(1,nsp+1)}
def app(d,exe):
    i=hashlib.sha256(open(d+'/Contents/Info.plist','rb').read()).digest(); r=open(d+'/Contents/_CodeSignature/CodeResources','rb').read(); rh=hashlib.sha256(r).digest()
    for a,ht,n,idt,sp in sigs(d+'/Contents/MacOS/'+exe): assert sp[1]==i and sp[3]==rh; print('OK',a,idt,n,'pages')
    f=plistlib.loads(r)['files2']; ici=set()
    for ro,_,fs in os.walk(d+'/Contents'):
        for x in fs: ici.add(os.path.relpath(ro+'/'+x,d+'/Contents'))
    for k,v in f.items():
        if isinstance(v,dict) and 'hash2' in v: assert hashlib.sha256(open(d+'/Contents/'+k,'rb').read()).digest()==v['hash2'],k; ici.discard(k)
        else: print('entrée',k,{q:(type(w).__name__) for q,w in v.items()} if isinstance(v,dict) else v)
    print('non listés:',ici)
D=sys.argv[1]; app(D+'/Contents/Resources/Gestes.app','gestes'); app(D,'bords-du-trackpad'); print([x[:4] for x in sigs(D+'/Contents/Resources/pochette.dylib')])
