from PIL import Image, ImageDraw
K=4; N=1024*K
im=Image.new('RGBA',(N,N),(0,0,0,0)); d=ImageDraw.Draw(im)
def c(x,y,l,h,r,col): d.rounded_rectangle([x*K,(1024-y-h)*K,(x+l)*K-1,(1024-y)*K-1],r*K,fill=tuple(round(v*255) for v in col)+(255,))
c(100,100,824,824,186,(.10,.10,.12)); c(232,292,560,440,64,(.22,.22,.25))
for (x,y,l,h),col in zip([(262,402,34,220),(728,402,34,220),(372,322,280,34),(372,668,280,34)],[(1,.82,.30),(.62,.86,1),(.48,.89,.58),(1,.48,.60)]): c(x,y,l,h,17,col)
im=im.resize((1024,1024),Image.LANCZOS); im.save('icone.png'); im.save('icone.icns')
j=Image.open('icone.icns'); print(j.info.get('sizes'))
