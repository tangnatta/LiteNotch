// The release this video is about. make.sh refuses to render if Cargo.toml says otherwise.
const VERSION='0.2.13-beta';
import * as THREE from 'three';
import { RoundedBoxGeometry } from 'three/addons/geometries/RoundedBoxGeometry.js';
import { RectAreaLightUniformsLib } from 'three/addons/lights/RectAreaLightUniformsLib.js';
// ?card is GitHub's social preview: one still at 2x, see card() below.
const CARD=location.search==='?card',W=CARD?2560:1920,H=CARD?1280:1080,K=30/1512,TOP=20.48,FONT='-apple-system, "SF Pro Display", system-ui';
const clamp=(x,a=0,b=1)=>Math.min(b,Math.max(a,x)), lerp=(a,b,t)=>a+(b-a)*t;
const ss=(a,b,t)=>{t=clamp((t-a)/(b-a));return t*t*t*(t*(6*t-15)+10)};
// stiffness 260, damping 28
const spring=t=>{if(t<=0)return 0;const w=Math.sqrt(260),z=28/(2*w),d=w*Math.sqrt(1-z*z);return 1-Math.exp(-z*w*t)*(Math.cos(d*t)+z*w/d*Math.sin(d*t))};
const cv=(w,h)=>{const c=document.createElement('canvas');c.width=w;c.height=h;return c};
const img=s=>new Promise((r,j)=>{const i=new Image();i.onload=()=>r(i);i.onerror=()=>j(s);i.src=s});
const rr=(c,x,y,w,h,r)=>{c.beginPath();c.roundRect(x,y,w,h,r)};

// ---------- UI layers from the app
const names=['closed-idle','closed-media','closed-g5w','closed-ggc','home','home-light','sessions','wellness','wander','notes','ask-claude','ask-codex','ask-anti','i-home','i-home-light','glass-i-home','i-closed','glass-i-music','glass-i-calendar','glass-i-clipboard','glass-i-body','glass-i-bodydry',...[0,1,2,3,4,5,6,7].map(i=>'glass-i-timer'+i)];
const UI={};
const box=i=>{const w=680,h=Math.round(i.height/4),c=cv(w,h),x=c.getContext('2d');x.drawImage(i,0,0,w,h);const d=x.getImageData(0,0,w,h).data;let a=w,b=0,t=h,u=0;for(let y=0;y<h;y++)for(let q=0;q<w;q++)if(d[(y*w+q)*4+3]>127){a=Math.min(a,q);b=Math.max(b,q+1);t=Math.min(t,y);u=Math.max(u,y+1)}return{x:a,y:t,w:b-a,h:u-t}};

// ---------- renderer
const renderer=new THREE.WebGLRenderer({antialias:false,preserveDrawingBuffer:true,powerPreference:'high-performance'});
renderer.setSize(W,H,false);renderer.toneMapping=THREE.NoToneMapping;renderer.autoClear=true;
RectAreaLightUniformsLib.init();
const scene=new THREE.Scene();scene.background=new THREE.Color('#07080B');
const cam=new THREE.PerspectiveCamera(28,W/H,.5,400);
const srgb=(c,mip=true)=>{const t=new THREE.CanvasTexture(c);t.colorSpace=THREE.SRGBColorSpace;t.anisotropy=16;t.generateMipmaps=mip;t.minFilter=mip?THREE.LinearMipmapLinearFilter:THREE.LinearFilter;return t};
{ // studio: soft boxes seen only in reflections
 const e=new THREE.Scene();e.background=new THREE.Color(0x020203);
 const p=(w,h,x,y,z,c,i)=>{const m=new THREE.Mesh(new THREE.PlaneGeometry(w,h),new THREE.MeshBasicMaterial({color:new THREE.Color(c).multiplyScalar(i),side:2}));m.position.set(x,y,z);m.lookAt(0,0,0);e.add(m)};
 p(26,9,0,20,4,'#ffffff',7);p(6,26,-24,6,-6,'#9cc4ff',5);p(5,26,25,8,-4,'#cfe0ff',4);p(30,3,0,9,26,'#ffffff',1.1);p(40,2,0,3,-26,'#88aaff',2);
 scene.environment=new THREE.PMREMGenerator(renderer).fromScene(e,.02).texture;scene.environmentIntensity=.55;
}
const alu=new THREE.MeshStandardMaterial({color:'#2b2c31',metalness:1,roughness:.36});
const aluHi=new THREE.MeshStandardMaterial({color:'#5b5d66',metalness:1,roughness:.2});
const blk=new THREE.MeshStandardMaterial({color:'#050506',metalness:.1,roughness:.5});
const shapeRR=(w,h,r)=>{const s=new THREE.Shape(),x=-w/2,y=-h/2;s.moveTo(x+r,y);s.lineTo(x+w-r,y);s.absarc(x+w-r,y+r,r,-Math.PI/2,0);s.lineTo(x+w,y+h-r);s.absarc(x+w-r,y+h-r,r,0,Math.PI/2);s.lineTo(x+r,y+h);s.absarc(x+r,y+h-r,r,Math.PI/2,Math.PI);s.lineTo(x,y+r);s.absarc(x+r,y+r,r,Math.PI,Math.PI*1.5);return s};
const slab=(w,h,r,d,b,m)=>new THREE.Mesh(new THREE.ExtrudeGeometry(shapeRR(w-2*b,h-2*b,r),{depth:d-2*b,bevelEnabled:true,bevelThickness:b,bevelSize:b,bevelSegments:5,curveSegments:24}),m);
const plane=(w,h,tex,o={})=>new THREE.Mesh(new THREE.PlaneGeometry(w,h),new THREE.MeshBasicMaterial({map:tex,transparent:true,depthWrite:false,...o}));

// ---------- MacBook
const mac=new THREE.Group();scene.add(mac);
const base=slab(31.4,22.4,1.25,1.15,.12,[alu,aluHi]);base.rotation.x=-Math.PI/2;base.position.y=.25;mac.add(base);
const DECK=1.41;
{ const well=slab(27.9,11.3,.5,.06,.02,blk);well.rotation.x=-Math.PI/2;well.position.set(0,DECK-.045,-3.6);mac.add(well);
 const rows=[[1.35,Array(14).fill(1)],[1.72,[...Array(13).fill(1),1.55]],[1.72,[1.55,...Array(13).fill(1)]],[1.72,[1.85,...Array(11).fill(1),1.85]],[1.72,[2.4,...Array(10).fill(1),2.4]],[1.72,[1,1,1,1.25,5.4,1.25,1,1,1,1]]];
 const lab=[['esc','F1','F2','F3','F4','F5','F6','F7','F8','F9','F10','F11','F12',''],['`','1','2','3','4','5','6','7','8','9','0','-','=','delete'],['tab',...'QWERTYUIOP[]\\'],['caps',...'ASDFGHJKL;\'','return'],['shift',...'ZXCVBNM,./','shift'],['fn','⌃','⌥','⌘','','⌘','⌥','◀','▲▼','▶']];
 const lc=cv(2760,1100),lx=lc.getContext('2d');lx.fillStyle='#e9edf5';lx.textAlign='center';lx.textBaseline='middle';
 const geo=[],mtl=new THREE.MeshStandardMaterial({color:'#0b0b0d',metalness:.05,roughness:.46});let z=-3.6-5.45;
 rows.forEach(([h,ws],ri)=>{const tot=ws.reduce((a,b)=>a+b),gap=.17,u=(27.4-gap*(ws.length-1))/tot;let x=-13.7;ws.forEach((w,i)=>{const kw=w*u,m=new THREE.Mesh(new RoundedBoxGeometry(kw,.22,h-.0,3,.09),mtl);m.position.set(x+kw/2,DECK+.05,z+h/2);mac.add(m);const s=lab[ri][i];lx.font=`500 ${s.length>1?24:38}px ${FONT}`;lx.fillText(s,(x+kw/2+13.8)*100,(z+h/2+3.6+5.5)*100);x+=kw+gap});z+=h+.17});
 const l=plane(27.6,11,srgb(lc),{color:'#8f97a6'});l.rotation.x=-Math.PI/2;l.position.set(0,DECK+.166,-3.6);mac.add(l);
 const tp=slab(13.2,7.9,.45,.05,.02,new THREE.MeshStandardMaterial({color:'#24252a',metalness:.9,roughness:.3}));tp.rotation.x=-Math.PI/2;tp.position.set(0,DECK-.03,6.6);mac.add(tp);
 const hinge=new THREE.Mesh(new THREE.CylinderGeometry(.42,.42,24,24),blk);hinge.rotation.z=Math.PI/2;hinge.position.set(0,1.35,-10.9);mac.add(hinge);
}
const lid=new THREE.Group();lid.position.set(0,1.45,-10.9);lid.rotation.x=-12*Math.PI/180;mac.add(lid);
{ const s=slab(31.4,21.3,1.15,.55,.1,[alu,aluHi]);s.position.set(0,10.45,-.62);lid.add(s);
 const b=new THREE.Mesh(new THREE.ShapeGeometry(shapeRR(31.1,21,1.02),24),new THREE.MeshBasicMaterial({color:'#020203'}));b.position.set(0,10.45,-.055);lid.add(b);}
const SY=TOP-19.48/2;
const wall=cv(3024,1964);
{ const c=wall.getContext('2d');let g=c.createLinearGradient(0,0,0,1964);g.addColorStop(0,'#131a35');g.addColorStop(.45,'#2a2750');g.addColorStop(.75,'#6b3a55');g.addColorStop(1,'#c4694a');c.fillStyle=g;c.fillRect(0,0,3024,1964);
 g=c.createRadialGradient(2150,900,0,2150,900,1100);g.addColorStop(0,'rgba(255,170,120,.55)');g.addColorStop(1,'rgba(255,150,110,0)');c.fillStyle=g;c.fillRect(0,0,3024,1964);
 g=c.createRadialGradient(700,300,0,700,300,1100);g.addColorStop(0,'rgba(70,140,220,.45)');g.addColorStop(1,'rgba(60,120,220,0)');c.fillStyle=g;c.fillRect(0,0,3024,1964);
 const hills=[['#3b2f5c','#2a2148',1080,90,.0016,.4],['#2b2549','#1c1838',1280,120,.0012,2],['#1a1935','#10112a',1500,130,.0015,4.1],['#0d1024','#070916',1720,90,.0019,1]];
 for(const[a,b,y,A,f,p]of hills){g=c.createLinearGradient(0,y-A,0,1964);g.addColorStop(0,a);g.addColorStop(1,b);c.fillStyle=g;c.beginPath();c.moveTo(0,1964);for(let x=0;x<=3024;x+=8)c.lineTo(x,y+Math.sin(x*f+p)*A+Math.sin(x*f*2.3+p*2)*A*.35);c.lineTo(3024,1964);c.fill()}
 if(!location.search){c.fillStyle='rgba(0,0,0,.18)';c.fillRect(0,0,3024,64);c.fillStyle='#f3f4f8';c.font=`600 26px ${FONT}`;c.textBaseline='middle';c.fillText('Finder',60,33);c.font=`400 26px ${FONT}`;['File','Edit','View','Go','Window'].forEach((s,i)=>c.fillText(s,180+[0,78,160,250,320][i],33));c.textAlign='right';c.fillText('Thu 24 Dec  9:41',2968,33)}}
window.wallpaper=()=>wall.toDataURL(); // ?wall: without the menu bar, for CardShots.swift
const wallBlur=cv(1512,982);{const c=wallBlur.getContext('2d');c.filter='blur(16px) saturate(1.35)';c.drawImage(wall,-24,-24,1560,1030)}
const scr=new THREE.Mesh(new THREE.ShapeGeometry(shapeRR(30,19.48,.45),16),new THREE.MeshBasicMaterial({map:srgb(wall)}));
{const p=scr.geometry.attributes.position,u=scr.geometry.attributes.uv;for(let i=0;i<p.count;i++)u.setXY(i,p.getX(i)/30+.5,p.getY(i)/19.48+.5)}
scr.position.set(0,SY,-.03);lid.add(scr);
const beamC=cv(512,8);{const c=beamC.getContext('2d'),g=c.createLinearGradient(0,0,512,0);g.addColorStop(0,'rgba(255,255,255,0)');g.addColorStop(.5,'rgba(255,255,255,.3)');g.addColorStop(1,'rgba(255,255,255,0)');c.fillStyle=g;c.fillRect(0,0,512,8)}
const beam=plane(5,19.48,srgb(beamC),{blending:THREE.AdditiveBlending});beam.position.set(0,SY,.09);beam.renderOrder=25;lid.add(beam);
const sheen=new THREE.Mesh(new THREE.PlaneGeometry(30,19.48),new THREE.MeshStandardMaterial({color:'#000',roughness:.1,metalness:0,transparent:true,blending:THREE.AdditiveBlending,depthWrite:false,envMapIntensity:.2,opacity:.3}));sheen.position.set(0,SY,.0);
const NC=cv(2720,1280),nx=NC.getContext('2d'),ntex=srgb(NC);
const notch=plane(680*K,320*K,ntex);notch.renderOrder=20;lid.add(notch);
const shC=cv(256,128);{const c=shC.getContext('2d');c.filter='blur(14px)';c.fillStyle='#000';rr(c,36,30,184,68,16);c.fill()}
const shTex=srgb(shC);const shadow=(w,h)=>{const s=plane(w*1.39,h*1.88,shTex);s.material.opacity=.6;return s};
const nsh=shadow(600*K,280*K);nsh.renderOrder=10;lid.add(nsh);
// lights
const key=new THREE.RectAreaLight('#fff',5,26,10);key.position.set(0,34,10);key.lookAt(0,4,0);scene.add(key);
const rimL=new THREE.RectAreaLight('#8fbaff',5,5,26);rimL.position.set(-30,14,-16);rimL.lookAt(0,8,-6);scene.add(rimL);
const glow=new THREE.RectAreaLight('#aab0cc',.75,28,17);glow.position.set(0,11,-12);glow.lookAt(0,7,8);scene.add(glow);
const pulseL=new THREE.PointLight('#33d06a',0,40,1.6);lid.add(pulseL);pulseL.position.set(2,15,5);
// floor: a mirrored Mac under a nearly opaque floor
let mirror;
const floorC=cv(1024,1024);{const c=floorC.getContext('2d'),g=c.createRadialGradient(512,512,40,512,512,512);g.addColorStop(0,'#1b1d24');g.addColorStop(.4,'#111318');g.addColorStop(1,'#07080B');c.fillStyle=g;c.fillRect(0,0,1024,1024)}
const floor=plane(260,260,srgb(floorC),{opacity:.9,depthWrite:true});floor.rotation.x=-Math.PI/2;floor.renderOrder=-5;scene.add(floor);
const contact=plane(48,38,shTex);contact.rotation.x=-Math.PI/2;contact.position.y=.02;contact.renderOrder=-4;contact.material.opacity=.85;scene.add(contact);

// ---------- hook: terminals adrift
const term=(title,lines,w=560,h=340,alert)=>{const c=cv(w*3,h*3),x=c.getContext('2d');x.scale(3,3);rr(x,0,0,w,h,12);x.clip();x.fillStyle='#15171d';x.fillRect(0,0,w,h);x.fillStyle='#22252d';x.fillRect(0,0,w,30);['#ff5f57','#febc2e','#28c840'].forEach((q,i)=>{x.fillStyle=q;x.beginPath();x.arc(18+i*20,15,6,0,7);x.fill()});x.fillStyle='#9aa1ae';x.font=`500 12px ${FONT}`;x.textAlign='center';x.fillText(title,w/2,19);x.textAlign='left';x.font='13px ui-monospace, "SF Mono", Menlo';lines.forEach((l,i)=>{x.fillStyle=l[1]||'#c9ced8';x.fillText(l[0],16,56+i*21)});x.strokeStyle=alert?'#ff6b5e':'rgba(255,255,255,.14)';x.lineWidth=alert?5:1.5;rr(x,.5,.5,w-1,h-1,12);x.stroke();const m=plane(w*K,h*K,srgb(c));m.userData.w=w;m.userData.h=h;return m};
const G='#4bd07f',D='#6f7684',A='#ffb454',C='#6cc7ff';
const wins=[
 [term('api-server — zsh',[['$ cargo build --release',C],['   Compiling serde v1.0.230',D],['   Compiling api-server v0.4.1',D],['warning: unused variable: `ctx`',A],['  --> src/routes.rs:88:9',D],['    Finished in 41.2s',G],['$ ▌']]),-430,300,1.2],
 [term('web — npm',[['$ npm run dev',C],['  ready in 412 ms',G],['  ➜ Local: http://localhost:5173/',D],['  [hmr] update /src/Login.tsx',D],['  [hmr] update /src/Login.tsx',D],['$ ▌']]),210,250,2.6],
 [term('agent — waiting',[['● I will run the test suite, then push.'],[''],['  cargo test --workspace && git push',C],[''],['  Waiting for your approval…','#ff8a7d'],['  > Allow     Deny',A]],520,260,true),-60,470,.7],
 [term('logs — tail -f',[['09:41:02 INFO  worker started',D],['09:41:03 INFO  job 1182 queued',D],['09:41:03 WARN  retrying in 2s',A],['09:41:05 INFO  job 1182 done',G],['09:41:07 INFO  job 1183 queued',D],['09:41:09 INFO  job 1183 done',G]],500,300),-150,360,3.9],
 [term('codex — session',[['› fix the login form',C],['  Reading src/Login.tsx',D],['  Editing src/Login.tsx',D],['  Running npm test',D],['  42 passed',G]],480,280),420,560,3.2],
 [term('git — feature/notch-ui',[['$ git status',C],['On branch feature/notch-ui'],['  modified: src/panel.rs',A],['  modified: src/state.rs',A],['$ git stash',C],['Saved working directory',D]],520,300),-560,600,2.4],
].map(([m,x,y,z],i)=>{m.renderOrder=30+Math.round(z*4);const s=shadow(m.userData.w*K,m.userData.h*K);s.renderOrder=m.renderOrder-1;lid.add(s,m);return{m,s,x,y,z,i}});
const icons=['♫','◷','▦','⧉','◔'].map((s,i)=>{const c=cv(256,256),x=c.getContext('2d');x.fillStyle='#262a33';rr(x,20,20,216,216,60);x.fill();x.strokeStyle='rgba(255,255,255,.2)';x.lineWidth=4;x.stroke();x.fillStyle=['#ff8fa3','#ffb454','#6cc7ff','#c4b5fd','#4bd07f'][i];x.font='130px -apple-system';x.textAlign='center';x.textBaseline='middle';x.fillText(s,128,134);const m=plane(1.5,1.5,srgb(c));m.renderOrder=60;lid.add(m);return m});

// ---------- carousel cards
const slabMat=new THREE.MeshPhysicalMaterial({color:'#0d0f16',metalness:0,roughness:.18,transparent:true,opacity:.86,clearcoat:1,clearcoatRoughness:.08,envMapIntensity:1.1});
const edgeMat=new THREE.MeshStandardMaterial({color:'#aab4cc',metalness:1,roughness:.18,transparent:true,opacity:.75});
let cards=[],deck=[];
const cardCv=n=>{const c=cv(2400,1120);c.getContext('2d').drawImage(UI[n],160,120,2400,1120,0,0,2400,1120);return c};
// ---------- proof tiles
const tiles=[['~15 MB','Memory, idle'],['< 0.5 %','CPU, idle'],['0','Required permissions'],['No telemetry','GPL-3.0 · open source']].map(([a,b],i)=>{const g=new THREE.Group(),w=7.7,h=4.1;const s=slab(w,h,.55,.35,.07,[slabMat.clone(),edgeMat.clone()]);s.position.z=-.36;g.add(s);const c=cv(1540,820),x=c.getContext('2d');x.textAlign='center';x.fillStyle='#f5f7fb';x.letterSpacing='-6px';x.font=`600 ${a.length>8?196:270}px ${FONT}`;x.fillText(a,770,430);x.letterSpacing='0px';x.fillStyle='#b4bccb';x.font=`500 98px ${FONT}`;x.fillText(b,770,630);const p=plane(w,h,srgb(c));p.renderOrder=81;p.position.z=.02;s.renderOrder=80;g.add(p);g.userData={s,p};scene.add(g);return g});
// ---------- logo
const logo=new THREE.Group();scene.add(logo);

// ---------- notch states
const S={}; // name → {img,x,y,w,h,ear,br,tc,kind}
const events=[ // [time, state, sweep?]
 [0,'none'],[7.5,'closed-media'],[9.0,'home'],[11.2,'ask-claude'],[14.15,'ask-codex'],[15.35,'ask-anti'],[16.65,'closed-g5w'],[18.7,'closed-ggc'],[20.5,'home'],[21.3,'closed-media'],[28.6,'notes'],[31.0,'wellness'],[32.6,'wander'],[33.9,'closed-media'],
 [34.35,'i-closed',.75],[35.15,'i-home'],[35.85,'i-home-light',.75],[36.95,'glass-i-home',.75]];
function path(c,s){const{x,y,w,h,ear:e,br,tc}=s;c.beginPath();if(tc>0){c.roundRect(x,y,w,h,[tc,tc,br,br]);return}
 c.moveTo(x,y);c.quadraticCurveTo(x+e,y,x+e,y+e);c.lineTo(x+e,y+h-br);c.quadraticCurveTo(x+e,y+h,x+e+br,y+h);c.lineTo(x+w-e-br,y+h);c.quadraticCurveTo(x+w-e,y+h,x+w-e,y+h-br);c.lineTo(x+w-e,y+e);c.quadraticCurveTo(x+w-e,y,x+w,y);c.closePath()}
function bars(c,t,s){const X=s.barX,on='#FF9E0A';c.fillStyle='#000';c.fillRect(X-1,s.y+s.h/2-8,18,16);c.fillStyle=on;for(let i=0;i<4;i++){const h=4+8*Math.abs(Math.sin(t*(3.1+i*.9)+i*1.7));c.beginPath();c.roundRect(X+i*4.4,s.y+s.h/2-h/2,2.4,h,1.2);c.fill()}}
function body(c,s,st,t,alpha,scale){ // one state's content inside a shape
 if(!st.img||alpha<=0)return;c.save();c.globalAlpha=alpha;const cx=340;c.translate(cx,s.y);c.scale(scale,scale);c.translate(-cx,-s.y);c.drawImage(st.img,0,0,680,st.img.height/4);if(st.barX)bars(c,t,st);c.restore()}
function drawState(c,t,s,layers,housing){
 c.save();path(c,s);c.clip();
 if(s.kind==='glass'){c.drawImage(wallBlur,416,0,680,320,0,0,680,320);c.fillStyle='rgba(20,20,26,.36)';c.fillRect(0,0,680,320);const g=c.createLinearGradient(s.x,s.y,s.x+s.w,s.y+s.h);g.addColorStop(0,'rgba(255,255,255,.20)');g.addColorStop(.35,'rgba(255,255,255,.03)');g.addColorStop(.7,'rgba(255,255,255,0)');g.addColorStop(1,'rgba(255,255,255,.12)');c.fillStyle=g;c.fillRect(0,0,680,320)}
 else{c.fillStyle=s.kind==='light'?'#f6f6f7':'#000';c.fillRect(0,0,680,320)}
 for(const[st,a,k]of layers)body(c,s,st,t,a,k);c.restore();
 if(s.kind==='glass'){c.save();path(c,s);c.clip();path(c,s);const g=c.createLinearGradient(0,s.y,0,s.y+s.h);g.addColorStop(0,'rgba(255,255,255,.75)');g.addColorStop(.3,'rgba(255,255,255,.18)');g.addColorStop(1,'rgba(255,255,255,.5)');c.strokeStyle=g;c.lineWidth=2.4;c.stroke();c.restore()}
 else if(s.h>60&&s.kind!=='light'){c.save();path(c,s);c.clip();path(c,s);c.strokeStyle='rgba(255,255,255,.13)';c.lineWidth=1.5;c.stroke();c.restore()}
 if(housing){c.fillStyle='#000';c.beginPath();c.moveTo(245,0);c.lineTo(245,22);c.quadraticCurveTo(245,32,255,32);c.lineTo(425,32);c.quadraticCurveTo(435,32,435,22);c.lineTo(435,0);c.fill();c.fillStyle='#0d1020';c.beginPath();c.arc(340,15,3.4,0,7);c.fill();c.fillStyle='#26345c';c.beginPath();c.arc(339.2,14.2,1.3,0,7);c.fill()}
}
const mix=(a,b,k)=>{const o={kind:b.kind};for(const q of['x','y','w','h','ear','br','tc'])o[q]=lerp(a[q],b[q],k);o.br=clamp(o.br,0,o.h/2);o.tc=clamp(o.tc,0,o.h/2);return o};
const CL={claude:13.5,codex:14.95,anti:16.15};
function cursor(c,t){const k=ss(12.1,13.2,t),out=1-ss(16.3,16.6,t);if(t<11.9||out<=0)return;const jx=Math.sin(t*1.7)*5,x=lerp(650,530,k)+jx*k,y=lerp(330,246,k)-Math.sin(k*3.14)*16+Math.cos(t*1.3)*2;let p=1;for(const q of Object.values(CL))p-=.14*Math.exp(-Math.pow((t-q)/.07,2));c.save();c.globalAlpha=out*ss(11.9,12.2,t);c.translate(x,y);c.scale(p*1.25,p*1.25);c.shadowColor='rgba(0,0,0,.5)';c.shadowBlur=18;c.shadowOffsetY=6;c.beginPath();[[0,0],[0,17],[3.9,13.4],[6.6,19.4],[9.3,18.2],[6.7,12.4],[12,12.2]].forEach((q,i)=>i?c.lineTo(...q):c.moveTo(...q));c.closePath();c.fillStyle='#000';c.fill();c.shadowColor='transparent';c.strokeStyle='#fff';c.lineWidth=1.3;c.stroke();c.restore()}
let sweepX=null;
function drawNotch(t){const c=nx;c.setTransform(4,0,0,4,0,0);c.clearRect(0,0,680,320);let i=events.length-1;while(events[i][0]>t)i--;
 const[t0,n,sw]=events[i],cur=S[n],prev=S[events[Math.max(0,i-1)][1]],dt=t-t0;sweepX=null;const hw=t<34.35;
 if(sw&&dt<sw){const X=lerp(-960,960,ss(0,sw,dt));sweepX=X;const lx=clamp(340+X,0,680);
  c.save();c.beginPath();c.rect(lx,0,680-lx,320);c.clip();drawState(c,t,prev,[[prev,1,1]],n==='i-closed');c.restore();
  c.save();c.beginPath();c.rect(0,0,lx,320);c.clip();drawState(c,t,cur,[[cur,1,1]],false);c.restore();return}
 const k=sw?1:spring(dt),same=prev.w===cur.w&&prev.h===cur.h;const s=mix(prev,cur,k);
 const slide=same&&n!=='closed-ggc'&&!n.startsWith('ask');
 drawState(c,t,s,[[prev,sw?0:1-ss(0,.14,dt),1],[cur,sw?1:ss(.06,.32,dt),lerp(.96,1,ss(.06,.4,dt))]],hw);
 // Allow: press, then a soft emerald wave
 for(const q of Object.values(CL)){const d=t-q;if(d>-.02&&d<.75){c.save();path(c,s);c.clip();c.fillStyle=`rgba(255,255,255,${.35*Math.exp(-d*14)})`;rr(c,437,225,178,34,9);c.fill();const r=ss(0,.75,d)*620,g=c.createRadialGradient(526,242,Math.max(0,r-130),526,242,r+1);g.addColorStop(0,'rgba(48,209,88,0)');g.addColorStop(.75,`rgba(48,209,88,${.34*(1-d/.75)})`);g.addColorStop(1,'rgba(48,209,88,0)');c.fillStyle=g;c.fillRect(0,0,680,320);c.restore()}}
 cursor(c,t)}

// ---------- camera keys: t, target x,y (pt from top centre), z (cm), dist, az, el, aperture, focus shift
const KEY=[
[0,-300,330,2,27,26,3,.10,0],[2.6,-40,380,2,27,12,1,.5,-6],[5.8,120,360,2,28,-6,0,.6,-7],
[7.4,30,110,0,17,-10,2,.10,0],[8.8,0,75,0,14,-6,2,.07,0],[10.9,0,212,0,21.8,2,-3,.06,0],
[12,0,215,1,21.5,-9,-3,.09,0],[16.3,0,215,1,20.8,8,-3,.09,0],
[17.5,0,46,0,10.4,-5,1,.05,0],[20.2,0,46,0,9.8,5,1,.05,0],
[21.7,0,440,7,25.5,-13,-4,.2,0],[27.3,0,440,7,25.5,12,-5,.2,0],
[28.7,0,212,0,21.8,-6,-3,.06,0],[33.6,0,208,0,20.8,6,-3,.06,0],
[34.4,0,170,0,20.5,3,-4,.05,0],[35.2,0,215,0,21.8,0,-4,.05,0],[38.3,0,212,0,21,-5,-3,.05,0],
[40.0,0,800,4,84,0,-1,.10,0],[43.8,0,800,4,80,0,0,.10,0],[60,0,800,4,80,0,0,.1,0]];
// The card's camera, in KEY's terms; SHIFT moves its target right of centre, clear of the words.
const SHOT=[0,0,-158,0,63,-4,-2,.05,0],SHIFT=CARD?.36:0;
function camAt(t){if(CARD)return SHOT;let i=0;while(i<KEY.length-2&&KEY[i+1][0]<=t)i++;const a=KEY[i],b=KEY[i+1],h=b[0]-a[0],u=clamp((t-a[0])/h),p=KEY[Math.max(0,i-1)],n=KEY[Math.min(KEY.length-1,i+2)];
 return a.map((v,j)=>{if(!j)return t;const m=(q,r,s)=>{const d1=(r[j]-q[j])/((r[0]-q[0])||1),d2=(s[j]-r[j])/((s[0]-r[0])||1);return d1*d2<=0?0:2*d1*d2/(d1+d2)};const m0=m(p,a,b)*h,m1=m(a,b,n)*h,u2=u*u,u3=u2*u;return(2*u3-3*u2+1)*v+(u3-2*u2+u)*m0+(-2*u3+3*u2)*b[j]+(u3-u2)*m1})}
const V=(x,y,z)=>new THREE.Vector3(x*K,TOP-y*K,z);
const R=Math.PI/180;
function placeCam(t,lx,ly,ap){if(t>=OUT){cam.position.set(lx*.0,300,30);cam.lookAt(0,300,0);cam.updateMatrixWorld();return}
 const[,x,y,z,d,az,el,,fs]=camAt(t),T=V(x,y,z),dir=new THREE.Vector3(Math.sin(az*R)*Math.cos(el*R),Math.sin(el*R),Math.cos(az*R)*Math.cos(el*R));
 const P=T.clone().addScaledVector(dir,d);lid.localToWorld(P);lid.localToWorld(T);cam.position.copy(P);cam.up.set(0,1,0);cam.lookAt(T);cam.updateMatrixWorld();
 const e=cam.matrixWorld.elements,f=d+fs; // lens sample: shift the eye, keep the focal plane still
 cam.position.addScaledVector(new THREE.Vector3(e[0],e[1],e[2]),lx*ap).addScaledVector(new THREE.Vector3(e[4],e[5],e[6]),ly*ap);
 cam.updateProjectionMatrix();const top=Math.tan(14*R),as=W/H;cam.projectionMatrix.elements[8]-=lx*ap/f/(top*as);cam.projectionMatrix.elements[9]-=ly*ap/f/top;}
const OUT=44.1;

// ---------- time → scene
function set(t){
 const out=t>=OUT;mac.visible=mirror.visible=floor.visible=contact.visible=!out;logo.visible=out;
 drawNotch(t);ntex.needsUpdate=true;
 const open=ss(11.2,11.7,t)*(1-ss(16.6,16.9,t));notch.position.set(0,TOP-160*K,.05+open*1.3);
 nsh.position.set(0,TOP-150*K,.04+open*.3);nsh.material.opacity=.75*Math.max(open,.0+(ss(9,9.3,t)*(1-ss(16.6,16.8,t))+ss(28.6,28.9,t)*(1-ss(33.8,34,t))+ss(35.15,35.4,t))*.6);
 beam.visible=sweepX!==null;if(beam.visible)beam.position.x=sweepX*K;
 const fade=1-ss(5.9,7.0,t);wins.forEach(({m,s,x,y,z,i})=>{const v=fade>0;m.visible=s.visible=v;if(!v)return;const b=1-fade;const p=V(x+Math.sin(t*.5+i)*14-b*x*.4,y+Math.cos(t*.4+i*2)*10+b*120,z+Math.sin(t*.6+i*1.4)*.25-b*2);m.position.copy(p);m.rotation.y=Math.sin(i*2.1+t*.3)*.07;s.position.copy(p);s.position.z-=.5;s.position.y-=.3;const pulse=i===2?.72+.28*Math.sin(t*5):1;m.material.opacity=fade;m.material.color.setScalar(i===2?.8+.4*pulse:.92);s.material.opacity=.6*fade});
 icons.forEach((m,i)=>{m.visible=fade>0;m.material.opacity=fade*.95;m.position.copy(V(110+i*92+Math.sin(t*.7+i)*12,120+Math.sin(t*.9+i*1.3)*22,2.2+i*.7));m.rotation.z=Math.sin(t*.8+i)*.12});
 // stacked requests behind the front one
 const adv=ss(14.05,14.4,t)+ss(15.25,15.6,t);deck.forEach((g,i)=>{const d=i+1-adv,a=open*ss(11.5,12.1,t)*clamp(d*3);g.visible=a>.01;g.position.copy(V(0,140+d*26,1.3-d*.55));g.scale.setScalar(1-d*.055);g.material.opacity=a;g.material.color.setScalar(1-.38*clamp(d*.6))});
 pulseL.intensity=0;for(const q of Object.values(CL)){const d=t-q;if(d>0)pulseL.intensity+=260*Math.exp(-d*4.5)*(1-Math.exp(-d*40))}
 // carousel
 const inn=spring((t-21.25)*.55),ret=ss(27.45,28.25,t),f=inn*(1-ret);let p=0;for(let i=0;i<4;i++)p+=ss(22.75+i*1.12,23.35+i*1.12,t);
 cards.forEach((g,i)=>{const j=i-p,a=clamp(f*1.3);g.visible=f>.004&&t>21.2&&t<28.4;if(!g.visible)return;const q=V(0,390,7);const tx=j*11.4,tz=7-Math.min(Math.abs(j),3)*3.4,ty=q.y+Math.abs(j)*.35;g.position.set(tx*f,lerp(TOP-1,ty,f),lerp(.2,tz,f));g.rotation.y=-clamp(j,-1.4,1.4)*.42*f;g.scale.setScalar(lerp(.12,1,f));const dim=1-.5*clamp(Math.abs(j));g.userData.p.material.opacity=a;g.userData.p.material.color.setScalar(dim);g.userData.s.material[0].opacity=.97*a;g.userData.s.material[1].opacity=.75*a;g.userData.sh.material.opacity=.5*a;const o=Math.round(100-Math.abs(j)*10);g.userData.sh.renderOrder=o-2;g.userData.s.renderOrder=o-1;g.userData.p.renderOrder=o});
 if(cards[1].visible){const n=clamp(Math.floor(t-22.9),0,7);if(cards[1].userData.n!==n){cards[1].userData.n=n;cards[1].userData.c.getContext('2d').clearRect(0,0,2400,1120);cards[1].userData.c.getContext('2d').drawImage(UI['glass-i-timer'+n],160,120,2400,1120,0,0,2400,1120);cards[1].userData.tex.needsUpdate=true}}
 if(cards[4].visible){const c=cards[4].userData.c.getContext('2d');c.setTransform(1,0,0,1,0,0);c.clearRect(0,0,2400,1120);c.drawImage(UI['glass-i-bodydry'],160,120,2400,1120,0,0,2400,1120);for(const[x0,x1,y,ph]of tanks){c.save();c.beginPath();c.moveTo(x0,1120);const slosh=9*Math.exp(-Math.max(0,t-26.6)*.9)+5;for(let x=x0;x<=x1;x+=6)c.lineTo(x,y+Math.sin(x*.0145+t*3.4+ph)*slosh+Math.sin(x*.031-t*2.3+ph)*slosh*.4);c.lineTo(x1,1120);c.closePath();c.clip();c.clearRect(x0,y-60,x1-x0,1120);c.drawImage(UI['glass-i-body'],160,120,2400,1120,0,0,2400,1120);
   const col=c.getImageData(Math.round(x0+30),Math.round(y+70),1,1).data;c.globalCompositeOperation='destination-over';c.fillStyle=`rgba(${col[0]},${col[1]},${col[2]},${col[3]/255})`;c.fillRect(x0,y-60,x1-x0,62);c.restore()}cards[4].userData.tex.needsUpdate=true}
 // tiles
 tiles.forEach((g,i)=>{const k=spring((t-39.7-i*.16)*.8),a=clamp(k*1.2)*(1-ss(43.3,43.9,t));g.visible=t>39.7&&a>.01;g.scale.setScalar(1.42);g.position.set((i-1.5)*11.5,3.4+(1-k)*-3+Math.sin(t*1.1+i)*.05,17);g.rotation.x=-.05+(1-k)*.8;g.userData.p.material.opacity=a;g.userData.s.material[0].opacity=.985*a;g.userData.s.material[1].opacity=.8*a});
 if(out){const k=spring((t-OUT)*.5);logo.position.set(0,302.7,0);logo.scale.setScalar(lerp(.8,1,k)*(1+.012*Math.sin((t-OUT)*1.9)));logo.rotation.set(.06*Math.sin(t*.8),lerp(-.9,0,k)+.13*Math.sin((t-OUT)*.9),0)}
}

// ---------- accumulate lens + shutter samples in linear float, then grade
const rt=new THREE.WebGLRenderTarget(W,H,{type:THREE.HalfFloatType,samples:4}),mk=()=>new THREE.WebGLRenderTarget(W,H,{type:THREE.FloatType,depthBuffer:false});
const acc=mk();const quad=new THREE.Mesh(new THREE.PlaneGeometry(2,2)),qs=new THREE.Scene(),qc=new THREE.OrthographicCamera(-1,1,1,-1,0,1);quad.frustumCulled=false;qs.add(quad);
const vs='varying vec2 v;void main(){v=uv;gl_Position=vec4(position.xy,0.,1.);}';
const addM=new THREE.ShaderMaterial({uniforms:{a:{value:rt.texture},w:{value:1}},vertexShader:vs,fragmentShader:'uniform sampler2D a;uniform float w;varying vec2 v;void main(){gl_FragColor=vec4(min(texture2D(a,v).rgb,vec3(6.))*w,1.);}',blending:THREE.CustomBlending,blendSrc:THREE.OneFactor,blendDst:THREE.OneFactor,depthTest:false,depthWrite:false});
const endM=new THREE.ShaderMaterial({uniforms:{a:{value:acc.texture},s:{value:0},f:{value:1}},vertexShader:vs,fragmentShader:`uniform sampler2D a;uniform float s,f;varying vec2 v;float h(vec2 p){vec3 q=fract(vec3(p.xyx)*.1031+s);q+=dot(q,q.yzx+33.33);return fract((q.x+q.y)*q.z);}
void main(){vec3 c=texture2D(a,v).rgb;c=mix(c,.8+.2*(1.-exp(-(c-.8)/.2)),step(.8,c));vec2 d=v-.5;c*=1.-.55*smoothstep(.32,.95,length(d*vec2(1.05,1.)));c*=f;c=mix(12.92*c,1.055*pow(max(c,0.),vec3(1./2.4))-.055,step(.0031308,c));float n=h(gl_FragCoord.xy)+h(gl_FragCoord.xy+71.7)-1.;gl_FragColor=vec4(c+n*.0065,1.);}`,depthTest:false,depthWrite:false});
const out=document.getElementById('out'),o=out.getContext('2d',{willReadFrequently:true});
function cap(t,a,b,y,txt,{size=54,weight=600,color='#f5f7fb',x=W/2,align='center',track=-.022,fi=.35}={}){const k=ss(a,a+fi,t)*(1-ss(b-fi*.8,b,t));if(k<=0)return;o.save();o.globalAlpha=k;o.textAlign=align;o.font=`${weight} ${size}px ${FONT}`;o.letterSpacing=(size*track)+'px';o.fillStyle=color;o.shadowColor='rgba(0,0,0,.75)';o.shadowBlur=26;const bl=(1-k)*7;if(bl>.2)o.filter=`blur(${bl}px)`;o.fillText(txt,x,y+(1-ss(a,a+.6,t))*16);o.restore()}
function foot(k){if(k<=0)return;const g=o.createLinearGradient(0,700,0,1080);g.addColorStop(0,'rgba(5,6,9,0)');g.addColorStop(1,`rgba(5,6,9,${.86*k})`);o.fillStyle=g;o.fillRect(0,700,W,380)}
const span=(t,a,b)=>ss(a,a+.5,t)*(1-ss(b-.4,b,t));
function titles(t){
 foot(Math.max(span(t,9.4,38.4),0));
 {const k=span(t,1.1,6.1);if(k>0){o.fillStyle=`rgba(6,7,11,${.5*k})`;o.fillRect(0,0,W,H)}}
 cap(t,1.3,3.5,575,'Stay in flow.',{size:138,track:-.035});cap(t,3.6,6.0,575,'Stop switching terminals.',{size:118,track:-.035});
 cap(t,9.5,11.35,930,'LiteNotch',{size:84,track:-.03});cap(t,9.75,11.35,992,'Rust + SwiftUI  ·  ~15 MB idle',{size:32,weight:500,color:'#b4bccb',track:0});
 cap(t,11.9,16.7,940,'Approve coding agents from the notch.',{size:58});cap(t,12.2,16.7,994,'Claude Code  ·  Codex  ·  Antigravity',{size:32,weight:500,color:'#b4bccb',track:0});
 cap(t,17.2,18.75,940,'5-hour and weekly limits, at a glance.',{size:58});cap(t,18.8,20.6,940,'One gauge for each Antigravity model group.',{size:58});
 ['Now Playing','Focus timer','Calendar','Clipboard history','Water and stretch'].forEach((s,i)=>cap(t,i?22.95+(i-1)*1.12:21.8,i==4?27.5:23.05+i*1.12,846,s,{size:42,fi:.18}));
 cap(t,22.0,28.4,964,'One quiet panel instead of five menu bar apps.',{size:54});
 cap(t,28.9,33.8,874,'NEW IN '+VERSION.toUpperCase(),{size:24,weight:600,color:'#ffb454',track:.12});
 cap(t,29.0,31.15,944,'Your Apple Notes, in the notch.',{size:58});cap(t,31.25,33.8,944,'Wellness: your day, in your own numbers.',{size:58});cap(t,31.5,33.8,996,'Stays on this Mac. Off until you turn it on.',{size:30,weight:500,color:'#b4bccb',track:0});
 cap(t,33.95,34.75,940,'Attached to the notch',{size:58});cap(t,34.8,35.9,940,'Or an Island, on any display',{size:58});cap(t,35.95,37.05,940,'Dark. Light.',{size:58});cap(t,37.1,38.5,940,'Or macOS 26 Liquid Glass.',{size:58});
 cap(t,39.8,43.8,104,'Built light. Private by default.',{size:62});
 const u=t-OUT;if(u>0){cap(t,OUT+.35,50.6,660,'LiteNotch',{size:112,track:-.035});cap(t,OUT+.6,50.6,718,'Approve coding agents from the notch. Stay in flow.',{size:32,weight:500,color:'#b4bccb',track:0});
  const k=ss(OUT+.8,OUT+1.3,t);o.save();o.globalAlpha=k;const w=1130,x=(W-w)/2,y=776;rr(o,x,y,w,84,42);o.fillStyle='rgba(255,255,255,.075)';o.fill();o.strokeStyle='rgba(255,255,255,.2)';o.lineWidth=1.5;o.stroke();o.font='500 31px ui-monospace, "SF Mono", Menlo';o.textBaseline='middle';const s='brew install --cask tangnatta/litenotch/litenotch'+(VERSION.includes('-')?'@beta':''),n=Math.floor(clamp((t-OUT-1.2)/1.9)*s.length);o.fillStyle='#4bd07f';o.fillText('$',x+42,y+43);o.fillStyle='#f0f3f8';o.fillText(s.slice(0,n),x+80,y+43);if(n<s.length||Math.sin(t*7)>0){o.fillStyle='#f0f3f8';o.fillRect(x+82+o.measureText(s.slice(0,n)).width,y+26,14,32)}o.restore();
  cap(t,OUT+1.5,50.6,908,'First time with this tap:  brew trust tangnatta/litenotch',{size:25,weight:500,color:'#8790a1',track:0});
  cap(t,OUT+2.2,50.6,980,'github.com/tangnatta/LiteNotch   ·   Apple silicon   ·   macOS 14+',{size:28,weight:500,color:'#b4bccb',track:0})}
}
// ---------- the social preview: closed on the MacBook, open on a monitor behind it
// Both screens are pictures of the live app taken by CardShots.swift. The displays are
// 688 and 800 pt wide, fewer than real ones, so the notch stays readable in a small image.
let panel,screens;const MW=39,MH=MW*9/16,PK=MW/800,NZ=1512/688; // cm, cm, cm per pt, and the notch plane's scale
function cardNotch(){
 notch.scale.setScalar(NZ);notch.position.set(0,TOP-160*K*NZ,0); // only for measuring, like panel
 notch.visible=nsh.visible=sheen.visible=false;
 if(panel)return;
 const tex=i=>{const c=cv(i.width,i.height);c.getContext('2d').drawImage(i,0,0);return srgb(c)};
 scr.material.map=tex(screens[0]);
 const m=new THREE.Group();m.position.set(0,TOP+6.8,-6);lid.add(m);
 const glowC=cv(1024,1024);{const q=glowC.getContext('2d'),r=q.createRadialGradient(512,512,0,512,512,512);r.addColorStop(0,'#232d5c');r.addColorStop(.5,'#12172c');r.addColorStop(1,'#07080b');q.fillStyle=r;q.fillRect(0,0,1024,1024)} // opaque: a faint alpha gradient bands
 const halo=plane(110,80,srgb(glowC));halo.position.set(0,-6,-3);
 const back=slab(MW+.9,MH+.9,.75,.8,.1,[alu,aluHi]);back.position.z=-.9;
 const bezel=new THREE.Mesh(new THREE.ShapeGeometry(shapeRR(MW+.7,MH+.7,.65),16),new THREE.MeshBasicMaterial({color:'#020203'}));bezel.position.z=-.07;
 const view=new THREE.Mesh(new THREE.ShapeGeometry(shapeRR(MW,MH,.35),16),new THREE.MeshBasicMaterial({map:tex(screens[1])})),p=view.geometry.attributes.position,u=view.geometry.attributes.uv;
 for(let i=0;i<p.count;i++)u.setXY(i,p.getX(i)/MW+.5,p.getY(i)/MH+.5);view.position.z=-.04;
 panel=new THREE.Mesh(new THREE.PlaneGeometry(680*PK,320*PK));panel.visible=false;panel.position.set(0,MH/2-160*PK,0); // only for measuring
 const ls=shadow(36,24);ls.position.set(0,-17,4.5);ls.renderOrder=22; // the MacBook's shadow on the monitor
 m.add(halo,back,bezel,view,panel,ls)}
function cardText(){ // 1280 x 640 units; no figures that change and no list of agents, so it rarely needs redrawing
 const wrong=[],safe=(n,l,t,r,b)=>{if(l<40||t<40||r>1240||b>600)wrong.push(n+' leaves the 40 px margin: '+[l,t,r,b].map(Math.round))};
 o.save();o.scale(2,2);
 const text=(s,x,y,size,weight,color,track=0,font=FONT)=>{o.font=`${weight} ${size}px ${font}`;o.letterSpacing=size*track+'px';o.fillStyle=color;o.fillText(s,x,y);const m=o.measureText(s);safe(s,x,y-m.actualBoundingBoxAscent,x+m.width,y+m.actualBoundingBoxDescent);if(x<480&&x+m.width>480)wrong.push(s+' runs under the panel');return m.width};
 o.save();rr(o,56,196,76,76,17);o.clip();o.drawImage(icon,56,196,76,76);o.restore();
 text('LiteNotch',150,256,64,700,'#f5f7fb',-.035);
 text('Your MacBook\u2019s notch as a',56,330,29,400,'#c9d0dd',-.012);text('small control centre.',56,368,29,400,'#c9d0dd',-.012);
 let x=56;for(const s of['Rust + SwiftUI','macOS 14+','Open source']){o.font=`500 16px ${FONT}`;o.letterSpacing='0px';const w=o.measureText(s).width+28;rr(o,x,404,w,36,18);o.fillStyle='rgba(255,255,255,.09)';o.fill();o.strokeStyle='rgba(255,255,255,.18)';o.lineWidth=1;o.stroke();text(s,x+14,427.5,16,500,'#e6eaf2');x+=w+9}
 text('tangnatta/LiteNotch',56,584,16,400,'#929bad',0,'SFMono');
 // where each notch lands on the card, and its caption under it
 for(const[n,m,s]of[['Closed',notch,S['closed-media']],['Open',panel,S['glass-i-home']]]){const at=(a,b)=>{const q=m.localToWorld(new THREE.Vector3((a-340)*m.geometry.parameters.width/680,(160-b)*m.geometry.parameters.width/680,0)).project(cam);return[(q.x+1)*640,(1-q.y)*320]},p=[[s.x,s.y],[s.x+s.w,s.y],[s.x,s.y+s.h],[s.x+s.w,s.y+s.h]].map(q=>at(...q)),X=p.map(q=>q[0]),Y=p.map(q=>q[1]);safe(n+' notch',Math.min(...X),Math.min(...Y),Math.max(...X),Math.max(...Y));
  const[cx,cy]=at(340,s.y+s.h);o.textAlign='center';o.font=`600 17px ${FONT}`;const half=o.measureText(n).width/2;o.textAlign='left';text(n,cx-half,cy+26,17,600,'#f5f7fb')}
 o.restore();
 window.wrong=wrong}
const GA=Math.PI*(3-Math.sqrt(5));
window.frame=(t,q=1)=>{set(t);if(CARD)cardNotch();const a=t>=OUT?0:camAt(t)[7],N=Math.round((a>.25?160:a>.15?64:a>.07?28:14)*q)||1;
 renderer.setRenderTarget(acc);renderer.setClearColor(0,1);renderer.clear();
 for(let i=0;i<N;i++){const r=Math.sqrt((i+.5)/N),th=i*GA,tt=t+((i*7%N)/N-.5)*(.5/60);placeCam(tt,r*Math.cos(th),r*Math.sin(th),a);const jx=((i*.7549+.5)%1-.5)*2/W,jy=((i*.5698+.5)%1-.5)*2/H;if(t>=OUT)cam.updateProjectionMatrix();cam.projectionMatrix.elements[8]+=jx-SHIFT;cam.projectionMatrix.elements[9]+=jy;cam.projectionMatrixInverse.copy(cam.projectionMatrix).invert();
  renderer.setRenderTarget(rt);renderer.autoClear=true;renderer.render(scene,cam);addM.uniforms.w.value=1/N;quad.material=addM;renderer.setRenderTarget(acc);renderer.autoClear=false;renderer.render(qs,qc)}
 const dip=ss(OUT-.35,OUT-.02,t)*(1-ss(OUT,OUT+.35,t));endM.uniforms.f.value=ss(0,.5,t)*(1-dip)*(1-ss(49.4,49.95,t));endM.uniforms.s.value=(t*7.13)%1;quad.material=endM;renderer.setRenderTarget(null);renderer.render(qs,qc);renderer.autoClear=true;
 o.globalAlpha=1;o.filter='none';o.drawImage(renderer.domElement,0,0);if(CARD){cardText();return}titles(t);const e=ss(49.4,49.95,t);if(e>0){o.fillStyle=`rgba(0,0,0,${e})`;o.fillRect(0,0,W,H)}};
window.send=async(a,b,url)=>{for(let i=a;i<b;i++){frame(i/60);await fetch(url+'?i='+i,{method:'POST',body:o.getImageData(0,0,W,H).data})}};

let tanks=[],icon;
if(CARD){out.width=W;out.height=H}
(async()=>{await Promise.all(names.map(async n=>UI[n]=await img('/ui/'+n+'.png')));icon=await img('/icon.png');if(CARD)screens=await Promise.all([img('/ui/card-mac.png'),img('/ui/card-monitor.png')]);if(CARD)document.fonts.add(await new FontFace('SFMono','url(/SFNSMono.ttf)').load());
 S.none={x:245,y:0,w:190,h:32,ear:0,br:10,tc:0,kind:'dark'};
 for(const n of['closed-idle','closed-media','closed-g5w','closed-ggc','home','home-light','sessions','wellness','wander','notes','ask-claude','ask-codex','ask-anti','i-home','i-home-light','i-closed']){const b=box(UI[n]),isl=n.startsWith('i-'),cl=n.includes('closed');S[n]={...b,img:UI[n],kind:n.includes('light')?'light':'dark',ear:isl?0:cl?6:10,br:cl?(isl?b.h/2:10):28,tc:isl?(cl?b.h/2:28):0}}
 S['glass-i-home']={...S['i-home'],img:UI['glass-i-home'],kind:'glass'};
 // equaliser: find its orange bars between the artwork and the camera
 for(const n of['closed-media','i-closed']){const s=S[n],c=cv(2720,240),x=c.getContext('2d');x.drawImage(UI[n],0,0);const y=Math.round((s.y+s.h/2)*4),d=x.getImageData(0,y,2720,1).data;let runs=[],on=false;for(let q=Math.round((s.x+(n==='i-closed'?18:26))*4);q<1360;q++){const h=d[q*4]>200&&d[q*4+1]>110&&d[q*4+1]<190&&d[q*4+2]<80;if(h&&!on)runs.push(q/4);on=h}s.barX=runs.length>=4?runs[runs.length-4]:0}
 cards=['glass-i-music','glass-i-timer0','glass-i-calendar','glass-i-clipboard','glass-i-body'].map(n=>{const g=new THREE.Group(),c=cardCv(n),tex=srgb(c),w=600*K,h=280*K;const s=slab(w,h,.6,.22,.045,[slabMat.clone(),edgeMat.clone()]);s.position.z=-.24;const p=plane(w,h,tex);p.position.z=.012;const sh=shadow(w,h);sh.position.set(0,-.4,-1);g.add(sh,s,p);g.userData={s,p,c,tex,sh};lid.add(g);return g});
 // tank rectangles, in card pixels: where the wet and the dry render differ
 {const a=cardCv('glass-i-body').getContext('2d').getImageData(0,0,1040,1120).data,b=cardCv('glass-i-bodydry').getContext('2d').getImageData(0,0,1040,1120).data;const df=(x,y)=>{const i=(y*1040+x)*4;return Math.abs(a[i]-b[i])+Math.abs(a[i+1]-b[i+1])+Math.abs(a[i+2]-b[i+2])+Math.abs(a[i+3]-b[i+3])>12};let on=false,st=0;const yy=930;for(let x=0;x<1040;x++){const h=df(x,yy);if(h&&!on)st=x;if(!h&&on&&x-st>150)tanks.push([st,x]);if(h!==on)on=h}tanks=tanks.map(([l,r],i)=>{let q=yy;while(q>0&&df(l+24,q))q--;return[l,r,q+1,i*1.9]})}
 deck=['ask-codex','ask-anti'].map((n,i)=>{const c=cv(2400,1120),x=c.getContext('2d');rr(x,40,0,2320,1120,112);x.clip();x.fillStyle='#000';x.fillRect(0,0,2400,1120);x.drawImage(UI[n],160,0,2400,1120,0,0,2400,1120);x.strokeStyle='rgba(255,255,255,.28)';x.lineWidth=8;rr(x,42,2,2316,1116,110);x.stroke();const m=plane(600*K,280*K,srgb(c));m.renderOrder=16-i;lid.add(m);return m});
 {const c=cv(1024,1024),x=c.getContext('2d');rr(x,0,0,1024,1024,232);x.clip();x.drawImage(icon,0,0,1024,1024);const p=plane(4.6,4.6,srgb(c));p.position.z=.02;const s=slab(4.6,4.6,1.04,.6,.06,[alu,aluHi]);s.position.z=-.62;s.renderOrder=-1;logo.add(s,p);const l=new THREE.PointLight('#fff',120,60);l.position.set(5,8,12);logo.add(l)}
 lid.updateWorldMatrix(true,true);
 mirror=new THREE.Group();const mm=mac.clone(true);mirror.add(mm);mirror.scale.y=-1;scene.add(mirror);
 // the mirror shares textures and materials; its hook windows and cards are not wanted
 {const l=mm.children[mm.children.length-1],keep=new Set([scr.geometry,notch.geometry]);l.children.slice().forEach((m,i)=>{if(i>1&&!(m.geometry===scr.geometry||m.geometry===notch.geometry))l.remove(m);if(m.geometry===notch.geometry)mirror.userData.n=m})}
 window.info={S:Object.fromEntries(Object.entries(S).map(([k,v])=>[k,[v.x,v.y,v.w,v.h,v.barX]])),tanks};window.ready=true})().catch(e=>{window.err=String(e.stack||e)});
