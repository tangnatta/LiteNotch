import numpy as np
from scipy.signal import fftconvolve, butter, sosfilt
from scipy.io import wavfile
# The 50 s cut with the feature chapters (film.js BEATS) put in at 21.3 s for 45.6 s.
C0=21.3; CH=45.6; DL=CH-7.1; TOT=50+DL
BEATS=[3.0,2.6,2.6,3.2,2.6,2.8,2.6,2.2,2.8,2.6,2.4,2.2,3.0,2.2,2.6,3.2,2.4,2.0,2.0,2.0]
L=lambda t:t if t<28.4 else t+DL  # a time of the 50 s cut, in the film
SR=48000; N=int(SR*TOT); rng=np.random.default_rng(4)
dry=np.zeros((N,2)); wet=np.zeros((N,2)); duck=np.ones(N)
def put(b,x,t,g=1,p=0):
    i=int(t*SR)
    if i>=N or i<0: return
    x=x[:N-i]; b[i:i+len(x),0]+=x*g*np.sqrt((1-p)/2)*1.2; b[i:i+len(x),1]+=x*g*np.sqrt((1+p)/2)*1.2
T=lambda d:np.arange(int(d*SR))/SR
hz=lambda m:440*2**((m-69)/12)
lp=lambda x,f,o=2:sosfilt(butter(o,f/(SR/2),output='sos'),x)
bp=lambda x,a,b:sosfilt(butter(2,[a/(SR/2),b/(SR/2)],'band',output='sos'),x)
def pad(m,d,br):
    t=T(d+1.6); x=0
    for det in(-.07,.0,.06):
        f=hz(m+det); ph=rng.random()*6.28
        for h in range(1,9): x=x+np.sin(2*np.pi*f*h*t+ph*h)/h**(2.6-br)
    e=np.minimum(1,t/.7)*np.minimum(1,np.maximum(0,(d+1.6-t)/1.6)); return x*e*.05
def mar(m,v=1):
    t=T(1.6); f=hz(m); return v*(np.sin(2*np.pi*f*t)*np.exp(-t*4.2)+.35*np.sin(2*np.pi*f*3.93*t)*np.exp(-t*15)+.12*np.sin(2*np.pi*f*9.2*t)*np.exp(-t*40))
def noise(d): return rng.standard_normal(int(d*SR))
bar=2.4; o=1.6  # 100 BPM; bar 5 lands on 11.2 where the approvals start
ch=[[47,54,61,62,66],[43,50,59,62,66],[50,57,61,64,66],[45,52,59,61,64]]
put(wet,pad(38,3.4,.2),0,.9)
for b in range(37):
    t=o+b*bar; c=ch[b%4]; full=4<=b<35
    for j,m in enumerate(c): put(wet,pad(m,bar,.5 if full else .1),t,.95 if full else .7,(j-2)*.3)
    if full: 
        x=T(bar); put(dry,np.sin(2*np.pi*hz(c[0]-12)*x)*np.minimum(1,x/.03)*np.exp(-x*.7),t,.17)
    pat=[0,3,6,8,11,14] if full else ([0,6,12] if b>=2 else [0])
    for k,s in enumerate(pat):
        m=[c[2],c[3],c[4],c[3]+12,c[4],c[2]+12][k]+(12 if full else 12); x=mar(m,.13 if full else .09); put(dry,x,t+s*.15,.6,.5*(-1)**k); put(wet,x,t+s*.15,.7,.5*(-1)**k)
    if full:
        for q in range(4):
            x=T(.3); put(dry,np.sin(2*np.pi*(46*x+18*(1-np.exp(-x*32))/8))*np.exp(-x*13),t+q*.6,.34 if q%2==0 else .2)
            h=bp(noise(.05),7000,14000)*np.exp(-T(.05)*90); put(dry,h,t+q*.6+.3,.05,.2)
for j,m in enumerate([38,50,57,62,64,66,69,74]): put(wet,pad(m,3.6,.35),L(44.8),1.0,(j-3.5)*.2)
for j,m in enumerate([62,66,69,74,78]): x=mar(m+12,.12); put(dry,x,L(44.8)+j*.09,.7,(j-2)*.3); put(wet,x,L(44.8)+j*.09,1,(j-2)*.3)
# foley
def click(t,g=1): x=bp(noise(.03),1800,6500)*np.exp(-T(.03)*190); put(dry,x,t,.32*g,.2); y=T(.03); put(dry,np.sin(2*np.pi*190*y)*np.exp(-y*130),t,.12*g)
def snap(t,g=1):
    y=T(.22); put(dry,np.sin(2*np.pi*(150*y-190*y*y))*np.exp(-y*26),t,.4*g); put(dry,bp(noise(.02),2500,9000)*np.exp(-T(.02)*260),t+.012,.24*g); put(wet,np.sin(2*np.pi*1180*y)*np.exp(-y*34),t+.015,.06*g)
def glass(t):
    y=T(1.1)
    for f,a,d in((1568,.13,6),(2349,.09,8),(3951,.045,13),(6270,.02,22)): x=np.sin(2*np.pi*f*y)*np.exp(-y*d)*a; put(dry,x,t,.55,.25); put(wet,x,t,.8,.25)
def whoosh(t,d,g=1,a=300,b=2600,rev=False):
    n=int(d*SR); x=rng.standard_normal(n); u=np.linspace(0,1,n); out=np.zeros(n)
    fs=np.geomspace(a,b,7)
    for i,f in enumerate(fs): out+=bp(x,f*.75,f*1.3)*np.exp(-((u-(i+.5)/7)/.16)**2)
    p=np.sin(np.pi*u)**1.4; put(dry,out*p,t,.10*g,-.2); put(wet,out*p,t,.10*g,.2)
def drop(t,f0,g=1):
    y=T(.35); f=f0*(1+.9*np.clip(y/.09,0,1)**2); x=np.sin(2*np.pi*np.cumsum(f)/SR)*np.exp(-y*15); put(wet,x,t,.13*g,.1); put(dry,x,t,.10*g,.1)
for t in(.8,1.9,3.1,4.3,5.2): put(wet,np.sin(2*np.pi*233*T(.5))*np.exp(-T(.5)*9),t,.09,-.3)
whoosh(5.8,1.5,1.2); snap(7.5,.5); snap(9.0); whoosh(11.05,.5,.7)
for t in(13.5,14.95,16.15): click(t); glass(t+.03)
snap(16.65,.7); click(18.7,.4); snap(20.5,.6); whoosh(21.2,.8,1.1)
k=CH/sum(BEATS); t=C0
for d in BEATS: whoosh(t-.2,.5,.45,500,3200); t+=d*k
snap(L(28.6),.9); whoosh(L(30.95),.35,.5); whoosh(L(32.55),.35,.5); snap(L(33.9),.5)
for t in(34.35,35.85,36.95): whoosh(L(t),.8,1.0,600,6000)
snap(L(35.15),.8); whoosh(L(38.5),1.4,1.0,250,1500)
for i in range(4):
    x=mar([74,78,81,86][i],.12); put(wet,x,L(39.75)+i*.16,1,(i-1.5)*.4); put(dry,x,L(39.75)+i*.16,.6,(i-1.5)*.4)
whoosh(L(43.7),.9,.8)
n=53
for i in range(n): click(L(45.3)+1.9*(i+1)/n+rng.uniform(-.006,.006),.16+.1*rng.random())
d=2.8; y=T(d); ir=np.stack([lp(rng.standard_normal(len(y)),5200)*np.exp(-y*2.3)*np.minimum(1,y/.012) for _ in range(2)],1); ir/=np.sqrt((ir**2).sum(0))
rev=np.stack([fftconvolve(wet[:,c],ir[:,c])[:N] for c in range(2)],1)
m=dry+wet*.6+rev*.42
m=sosfilt(butter(2,28/(SR/2),'high',output='sos'),m,axis=0); tt=np.arange(N)/SR; m*=(np.clip(tt/.6,0,1)*np.clip((TOT-tt)/1.6,0,1))[:,None]
m=np.tanh(m/np.percentile(np.abs(m),99.9)*.8)*.9; wavfile.write('mix.wav',SR,(m*32767).astype(np.int16)); print('peak',abs(m).max())
