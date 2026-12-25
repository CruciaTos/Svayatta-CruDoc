/* Neck and shoulder exercises (28 from lib.json + 5 extra with info). */
const GRIP = {fin:.78,th:[.6,.5,0]};
const WHEEL_C = [-.18,1.36,.36];
const wheelPt = a => [
 +(WHEEL_C[0]+.4*Math.sin(a*Math.PI/180)).toFixed(3),
 +(WHEEL_C[1]-.4*Math.cos(a*Math.PI/180)).toFixed(3),
 .22
];

export default {
 'neck-chin-tuck':{base:'sit',yaw:80,pitch:4,frame:'head|C\\d|hum|chest',
  keys:[
   [0,{eff:.1},0],
   [1.5,{cer:[-13,0,0],head:[13,0,0],eff:1},1],
   [2.3,{cer:[-13,0,0],head:[13,0,0],eff:1},2],
   [4.2,{cer:[-13,0,0],head:[13,0,0],eff:1},3],
   [5.8,{eff:.1},3]
  ]},

 'neck-rotation':{base:'sit',yaw:15,pitch:5,frame:'head|C\\d|hum|chest',
  keys:[
   [0,{eff:.1},0],
   [1.6,{cer:[0,0,58],head:[0,0,12],eff:1},1],
   [2.3,{cer:[0,0,58],head:[0,0,12],eff:.8},2],
   [3.6,{eff:.1},2],
   [5.2,{cer:[0,0,-58],head:[0,0,-12],eff:1},3],
   [5.9,{cer:[0,0,-58],head:[0,0,-12],eff:.8},3],
   [7.2,{eff:.1},0]
  ]},

 'shoulder-pendulum':{base:'stand',yaw:-72,pitch:10,side:true,flow:true,
  props:[['table',{at:[.22,0,.58],w:.6,d:.5,h:.72}]],
  pose:{root:{pitch:30,y:-.03},footL:{x:.03,z:.13},footR:{x:.04,z:-.15},lum:[16,0,0],tho:[12,0,0],handL:{p:[.18,.73,.45],f:[0,0,1],n:[0,-1,0],pole:[.3,.2,-.8]}},
  keys:[
   [0,{shR:[90,53,0],elR:5,eff:0},0],
   [.9,{root:{pitch:32,z:.035},shR:[90,70,0],elR:5,eff:0},1],
   [1.8,{root:{pitch:29,z:-.035},shR:[90,40,0],elR:5,eff:0},2],
   [2.7,{root:{pitch:30,x:.03,roll:-2},shR:[35,56,0],elR:5,eff:0},2],
   [3.6,{root:{pitch:30,x:-.03,roll:2},shR:[145,56,0],elR:5,eff:0},2],
   [4.5,{root:{pitch:31,z:.03},shR:[90,68,0],elR:5,eff:0},3],
   [5.4,{root:{pitch:30,x:-.03,roll:2},shR:[145,56,0],elR:5,eff:0},3],
   [6.3,{shR:[90,53,0],elR:5,eff:0},0]
  ]},

 'shoulder-wall-slide':{base:'stand',yaw:-125,pitch:8,
  props:[['wall',{at:[0,0,.28]}]],
  pose:{root:{y:-.02},gir:[-8,0],fin:.25,footL:{x:.03,z:.08},footR:{x:.03,z:-.10}},
  keys:[
   [0,{hand:{p:[-.18,1.47,.24],f:[0,1,0],n:[0,0,1],pole:[-.2,-.8,.55]},eff:.2},0],
   [2.0,{hand:{p:[-.18,1.85,.24],f:[0,1,0],n:[0,0,1],pole:[-.2,-.8,.55]},gir:[-10,0],eff:1},1],
   [2.8,{hand:{p:[-.18,1.85,.24],f:[0,1,0],n:[0,0,1],pole:[-.2,-.8,.55]},gir:[-10,0],eff:1},2],
   [5.0,{hand:{p:[-.18,1.47,.24],f:[0,1,0],n:[0,0,1],pole:[-.2,-.8,.55]},eff:.2},3]
  ]},

 'shoulder-ext-rotation':{base:'stand',yaw:18,pitch:6,side:true,
  props:[['anchorpost',{at:[.55,0,.35]}],['band',{pts:['handR',[.55,1.08,.35]],col:'coral'}]],
  pose:{...GRIP,proR:0,elR:90},
  keys:[
   [0,{shR:[0,8,-35],effR:.15},0],
   [.6,{shR:[0,8,-35],effR:.2},1],
   [2.0,{shR:[0,8,58],effR:1},2],
   [2.6,{shR:[0,8,58],effR:1},2],
   [4.6,{shR:[0,8,-35],effR:.15},3]
  ]},

 'shoulder-scap-squeeze':{base:'stand',yaw:-155,pitch:8,
  pose:{el:14},
  keys:[
   [0,{gir:[0,0],sh:[0,6,0],eff:.1},0],
   [1.6,{gir:[-10,-20],sh:[-20,8,12],eff:1},1],
   [3.6,{gir:[-10,-20],sh:[-20,8,12],eff:1},2],
   [5.4,{gir:[0,0],sh:[0,6,0],eff:.1},3]
  ]},

 'shoulder-cross-body-stretch':{base:'stand',yaw:25,pitch:8,side:true,
  pose:{finL:.35},
  keys:[
   [0,{shR:[45,25,0],elR:16,handL:{p:[.18,1.10,.15],f:[0,.9,.4],n:[-.5,0,-.86],pole:[.4,-1,-.2]},effR:0},0],
   [1.5,{shR:[138,88,0],elR:12,girR:[0,6],handL:{p:[.02,1.38,.165],f:[0,1,0],n:[0,0,-1],pole:[.3,-1,.2]},effR:-.6},1],
   [2.4,{shR:[144,88,0],elR:12,girR:[0,10],handL:{p:[.01,1.38,.155],f:[0,1,0],n:[0,0,-1],pole:[.3,-1,.2]},effR:-1},2],
   [5.2,{shR:[144,88,0],elR:12,girR:[0,10],handL:{p:[.01,1.38,.155],f:[0,1,0],n:[0,0,-1],pole:[.3,-1,.2]},effR:-1},2],
   [6.8,{shR:[45,25,0],elR:16,handL:{p:[.18,1.10,.15],f:[0,.9,.4],n:[-.5,0,-.86],pole:[.4,-1,-.2]},effR:0},0]
  ]},

 'neck-isometric-flexion':{base:'sit',yaw:40,pitch:5,frame:'head|C\\d|hum|chest',
  pose:{finR:.2},
  keys:[
   [0,{handR:{p:[-.005,1.305,.1],f:[.82,.57,-.05],n:[0,-.15,-.99],pole:[-.9,-.7,.3]},eff:.1},0],
   [1.2,{cer:[2,0,0],handR:{p:[-.005,1.305,.1],f:[.82,.57,-.05],n:[0,-.15,-.99],pole:[-.9,-.7,.3]},eff:1},1],
   [2.6,{cer:[2,0,0],handR:{p:[-.005,1.305,.1],f:[.82,.57,-.05],n:[0,-.15,-.99],pole:[-.9,-.7,.3]},eff:1},2],
   [4.2,{cer:[2,0,0],handR:{p:[-.005,1.305,.1],f:[.82,.57,-.05],n:[0,-.15,-.99],pole:[-.9,-.7,.3]},eff:1},3],
   [5.4,{handR:{p:[-.005,1.305,.1],f:[.82,.57,-.05],n:[0,-.15,-.99],pole:[-.9,-.7,.3]},eff:.1},3]
  ]},

 'neck-isometric-extension':{base:'sit',yaw:125,pitch:8,frame:'head|C\\d|hum|chest',
  pose:{finR:.25},
  keys:[
   [0,{handR:{p:[-.005,1.30,-.128],f:[.85,.45,.2],n:[-.1,-.2,.97],pole:[-1,-.1,-.1]},eff:.1},0],
   [1.2,{cer:[-2,0,0],head:[1,0,0],handR:{p:[-.005,1.30,-.128],f:[.85,.45,.2],n:[-.1,-.2,.97],pole:[-1,-.1,-.1]},eff:1},1],
   [2.6,{cer:[-2,0,0],head:[1,0,0],handR:{p:[-.005,1.30,-.128],f:[.85,.45,.2],n:[-.1,-.2,.97],pole:[-1,-.1,-.1]},eff:1},2],
   [4.2,{cer:[-2,0,0],head:[1,0,0],handR:{p:[-.005,1.30,-.128],f:[.85,.45,.2],n:[-.1,-.2,.97],pole:[-1,-.1,-.1]},eff:1},3],
   [5.4,{handR:{p:[-.005,1.30,-.128],f:[.85,.45,.2],n:[-.1,-.2,.97],pole:[-1,-.1,-.1]},eff:.1},3]
  ]},

 'neck-scapular-setting':{base:'stand',yaw:-148,pitch:8,
  pose:{el:12},
  keys:[
   [0,{gir:[0,0],sh:[0,6,0],eff:.1},0],
   [1.5,{gir:[-12,-18],sh:[-16,7,10],eff:1},1],
   [3.6,{gir:[-12,-18],sh:[-16,7,10],eff:1},2],
   [5.2,{gir:[0,0],sh:[0,6,0],eff:.1},3]
  ]},

 'shoulder-band-row':{base:'stand',yaw:-65,pitch:10,
  props:[['anchorpost',{at:[0,0,.95]}],['band',{pts:['handR',[0,1.25,.95],'handL'],col:'teal'}]],
  pose:{...GRIP,pro:0},
  keys:[
   [0,{sh:[90,56,0],el:28,gir:[0,4],eff:.2},0],
   [.6,{sh:[90,52,0],el:34,gir:[0,0],eff:.3},1],
   [2.0,{sh:[-80,26,0],el:96,gir:[-4,-20],eff:1},2],
   [2.6,{sh:[-80,26,0],el:96,gir:[-4,-20],eff:1},2],
   [4.8,{sh:[90,56,0],el:28,gir:[0,4],eff:.2},3]
  ]},

 'shoulder-int-rotation-band':{base:'stand',yaw:-22,pitch:8,side:true,
  props:[
   ['anchorpost',{at:[-.75,0,.10]}],
   ['band',{pts:['handR',[-.75,1.08,.10]],col:'coral'}],
   ['towelroll',{at:[-.17,1.17,-.02],r:.032,len:.16,ry:90}]
  ],
  pose:{...GRIP,proR:0,elR:90},
  keys:[
   [0,{shR:[0,14,48],effR:.15},0],
   [.6,{shR:[0,14,44],effR:.25},1],
   [2.0,{shR:[0,14,-36],effR:1},2],
   [2.5,{shR:[0,14,-36],effR:1},2],
   [4.5,{shR:[0,14,48],effR:.15},3]
  ]},

 'shoulder-serratus-punch':{base:'crook',yaw:-90,pitch:20,side:true,
  pose:{foot:{x:.02,z:.42},shR:[90,90,0],elR:4,proR:0},
  keys:[
   [0,{girR:[0,-4],effR:.15},0],
   [1.6,{girR:[0,20],effR:1},1],
   [2.3,{girR:[0,20],effR:1},2],
   [4.2,{girR:[0,-4],effR:.15},3]
  ]},

 'shoulder-assisted-flexion':{base:'stand',yaw:52,pitch:8,side:true,
  props:[['wand',{hand:'both',len:.95}]],
  pose:{...GRIP,pro:75},
  keys:[
   [0,{sh:[90,14,0],el:12,effL:.1,effR:.05},0],
   [1.8,{sh:[90,136,0],el:8,effL:.8,effR:.25},1],
   [2.5,{sh:[90,136,0],el:8,effL:.8,effR:.25},2],
   [4.6,{sh:[90,14,0],el:12,effL:.1,effR:.05},3]
  ]},

 'shoulder-sleeper-stretch':{base:'sideR',yaw:-35,pitch:22,side:true,
  pose:{handR:null,elR:92,proR:0,finR:.2,finL:.25,hipR:[35,0,0],hipL:[38,-6,0],knL:64},
  props:[['pillow',{at:[-.72,.035,-.17],w:.24,h:.09,d:.3}]],
  keys:[
   [0,{shR:[95,85,-88],handL:{p:[-.60,.30,.235],f:[.15,-.75,.65],n:[1,.1,-.1],pole:[-.3,1,-.2]},effR:0},0],
   [1.8,{shR:[95,85,-138],handL:{p:[-.415,.255,.235],f:[-.3,-.6,.75],n:[.72,-.69,-.2],pole:[-.3,1,-.2]},effR:-1},1],
   [4.6,{shR:[95,85,-138],handL:{p:[-.415,.255,.235],f:[-.3,-.6,.75],n:[.72,-.69,-.2],pole:[-.3,1,-.2]},effR:-1},2],
   [6.2,{shR:[95,85,-88],handL:{p:[-.60,.30,.235],f:[.15,-.75,.65],n:[1,.1,-.1],pole:[-.3,1,-.2]},effR:0},3]
  ]},

 'neck-deep-flexor-nod':{base:'crook',yaw:88,pitch:16,frame:'head|C\\d|hum|chest',
  props:[['flattowel',{at:[0,0,-.72],w:.28,d:.24}],['flattowel',{at:[0,.01,-.72],w:.26,d:.22}]],
  keys:[
   [0,{cer:[0,0,0],head:[0,0,0],eff:.1},0],
   [1.5,{cer:[3,0,0],head:[14,0,0],eff:1},1],
   [2.4,{cer:[3,0,0],head:[14,0,0],eff:1},2],
   [4.6,{cer:[3,0,0],head:[14,0,0],eff:1},3],
   [6.2,{cer:[0,0,0],head:[0,0,0],eff:.1},3]
  ]},

 'neck-isometric-side':{base:'sit',yaw:-25,pitch:6,side:true,frame:'head|C\\d|hum|chest',
  pose:{finR:.2},
  keys:[
   [0,{handR:{p:[-.088,1.315,-.005],f:[.25,.95,-.1],n:[.97,-.25,0],pole:[-1,-.5,.15]},effR:.1},0],
   [1.2,{cer:[0,2,0],handR:{p:[-.088,1.315,-.005],f:[.25,.95,-.1],n:[.97,-.25,0],pole:[-1,-.5,.15]},effR:1},1],
   [2.6,{cer:[0,2,0],handR:{p:[-.088,1.315,-.005],f:[.25,.95,-.1],n:[.97,-.25,0],pole:[-1,-.5,.15]},effR:1},2],
   [4.2,{cer:[0,2,0],handR:{p:[-.088,1.315,-.005],f:[.25,.95,-.1],n:[.97,-.25,0],pole:[-1,-.5,.15]},effR:1},3],
   [5.4,{handR:{p:[-.088,1.315,-.005],f:[.25,.95,-.1],n:[.97,-.25,0],pole:[-1,-.5,.15]},effR:.1},3]
  ]},

 'neck-isometric-rotation':{base:'sit',yaw:28,pitch:6,side:true,frame:'head|C\\d|hum|chest',
  pose:{finR:.2},
  keys:[
   [0,{handR:{p:[-.082,1.25,.052],f:[.1,.95,-.28],n:[.85,-.1,-.52],pole:[-1,-.7,.2]},effR:.1},0],
   [1.2,{cer:[0,0,3],head:[0,0,1],handR:{p:[-.082,1.25,.052],f:[.1,.95,-.28],n:[.85,-.1,-.52],pole:[-1,-.7,.2]},effR:1},1],
   [2.6,{cer:[0,0,3],head:[0,0,1],handR:{p:[-.082,1.25,.052],f:[.1,.95,-.28],n:[.85,-.1,-.52],pole:[-1,-.7,.2]},effR:1},2],
   [4.2,{cer:[0,0,3],head:[0,0,1],handR:{p:[-.082,1.25,.052],f:[.1,.95,-.28],n:[.85,-.1,-.52],pole:[-1,-.7,.2]},effR:1},3],
   [5.4,{handR:{p:[-.082,1.25,.052],f:[.1,.95,-.28],n:[.85,-.1,-.52],pole:[-1,-.7,.2]},effR:.1},3]
  ]},

 'shoulder-band-abduction':{base:'stand',yaw:-20,pitch:8,side:true,
  props:[['band',{pts:['footR','handR'],col:'coral',noSag:true}]],
  pose:{...GRIP,proR:0,elR:8},
  keys:[
   [0,{shR:[0,19,20],effR:.15},0],
   [.6,{shR:[0,23,25],effR:.25},1],
   [2.0,{shR:[0,88,36],effR:1},2],
   [2.6,{shR:[0,88,36],effR:1},2],
   [4.8,{shR:[0,19,20],effR:.15},3]
  ]},

 'shoulder-wall-pushup':{base:'stand',yaw:-115,pitch:8,
  props:[['wall',{at:[0,0,.52]}]],
  pose:{fin:.25},
  keys:[
   [0,{root:{pitch:11,z:-0.09,y:-0.012},foot:{x:.04,z:-.22,heel:3},hand:{p:[-.22,1.36,.505],f:[0,1,0],n:[0,0,1],pole:[-.6,-.6,-.5]},gir:[0,4],eff:0.2},0],
   [0.9,{root:{pitch:17,z:-0.03,y:-0.02},foot:{x:.04,z:-.22,heel:6},hand:{p:[-.22,1.36,.505],f:[0,1,0],n:[0,0,1],pole:[-.6,-.6,-.5]},gir:[0,-2],eff:0.6},1],
   [1.9,{root:{pitch:25,z:0.05,y:-0.035},foot:{x:.04,z:-.22,heel:11},hand:{p:[-.22,1.36,.505],f:[0,1,0],n:[0,0,1],pole:[-.6,-.6,-.5]},gir:[0,-6],eff:0.8},1],
   [2.3,{root:{pitch:25,z:0.05,y:-0.035},foot:{x:.04,z:-.22,heel:11},hand:{p:[-.22,1.36,.505],f:[0,1,0],n:[0,0,1],pole:[-.6,-.6,-.5]},gir:[0,-6],eff:0.8},1],
   [3.8,{root:{pitch:11,z:-0.09,y:-0.012},foot:{x:.04,z:-.22,heel:3},hand:{p:[-.22,1.36,.505],f:[0,1,0],n:[0,0,1],pole:[-.6,-.6,-.5]},gir:[0,12],eff:1},2],
   [4.3,{root:{pitch:11,z:-0.09,y:-0.012},foot:{x:.04,z:-.22,heel:3},hand:{p:[-.22,1.36,.505],f:[0,1,0],n:[0,0,1],pole:[-.6,-.6,-.5]},gir:[0,18],eff:1},3],
   [5.0,{root:{pitch:11,z:-0.09,y:-0.012},foot:{x:.04,z:-.22,heel:3},hand:{p:[-.22,1.36,.505],f:[0,1,0],n:[0,0,1],pole:[-.6,-.6,-.5]},gir:[0,4],eff:0.2},3]
  ]},

 'shoulder-shrug':{base:'stand',yaw:15,pitch:5,frame:'head|C\\d|clav|scap|hum|chest',
  keys:[
   [0,{gir:[-4,0],sh:[0,6,0],eff:.1},0],
   [1.5,{gir:[22,0],sh:[0,5,0],eff:1},1],
   [2.6,{gir:[22,0],sh:[0,5,0],eff:1},2],
   [4.6,{gir:[-4,0],sh:[0,6,0],eff:.1},3]
  ]},

 'neck-levator-stretch':{base:'sit',yaw:-18,pitch:8,side:true,
  pose:{finR:.55,girR:[-8,0]},
  keys:[
   [0,{handR:{p:[-.22,.452,-.02],f:[.4,-.85,0],n:[.92,.38,0],pole:[-.6,-.2,-.7]},cer:[0,0,0],head:[0,0,0],effR:0},0],
   [1.5,{handR:{p:[-.22,.452,-.02],f:[.4,-.85,0],n:[.92,.38,0],pole:[-.6,-.2,-.7]},cer:[0,0,-40],head:[0,0,-6],effR:-.3},1],
   [2.8,{handR:{p:[-.22,.452,-.02],f:[.4,-.85,0],n:[.92,.38,0],pole:[-.6,-.2,-.7]},cer:[34,-12,-40],head:[10,-4,-6],effR:-1},2],
   [5.6,{handR:{p:[-.22,.452,-.02],f:[.4,-.85,0],n:[.92,.38,0],pole:[-.6,-.2,-.7]},cer:[34,-12,-40],head:[10,-4,-6],effR:-1},3],
   [7.2,{handR:{p:[-.22,.452,-.02],f:[.4,-.85,0],n:[.92,.38,0],pole:[-.6,-.2,-.7]},cer:[0,0,0],head:[0,0,0],effR:0},3]
  ]},

 'neck-wall-retraction':{base:'stand',yaw:82,pitch:5,
  props:[['wall',{at:[0,0,-.14],side:'back'}]],
  pose:{foot:{x:.03,z:.07},root:{z:-.02}},
  keys:[
   [0,{cer:[0,0,0],head:[0,0,0],eff:.1},0],
   [1.5,{cer:[-14,0,0],head:[14,0,0],eff:1},1],
   [2.4,{cer:[-14,0,0],head:[14,0,0],eff:1},2],
   [4.4,{cer:[-14,0,0],head:[14,0,0],eff:1},3],
   [6.0,{cer:[0,0,0],head:[0,0,0],eff:.1},3]
  ]},

 'shoulder-ext-rotation-90':{base:'stand',yaw:-52,pitch:8,side:true,
  props:[['anchorpost',{at:[-.42,0,.78]}],['band',{pts:['handR',[-.42,1.38,.78]],col:'teal'}]],
  pose:{...GRIP,proR:0,elR:90},
  keys:[
   [0,{shR:[0,88,0],effR:.15},0],
   [.6,{shR:[0,88,0],effR:.2},1],
   [2.0,{shR:[0,88,78],effR:1},2],
   [2.6,{shR:[0,88,78],effR:1},2],
   [4.6,{shR:[0,88,0],effR:.15},3]
  ]},

 'shoulder-prone-horizontal-abduction':{base:'prone',yaw:-18,pitch:22,side:true,noBase:true,surf:.68,
  props:[['plinth',{at:[.18,0,-.05],w:.68,len:1.9,h:.68}]],
  pose:{shL:[0,12,0],elL:18,proL:70,elR:8,proR:0},
  keys:[
   [0,{shR:[90,90,0],effR:.1},0],
   [1.6,{shR:[0,88,70],effR:1},1],
   [2.3,{shR:[0,88,70],effR:1},2],
   [4.5,{shR:[90,90,0],effR:.1},3]
  ]},

 'shoulder-towel-stretch':{base:'stand',yaw:-155,pitch:8,side:true,
  props:[['towel',{pts:['handL',[.05,1.26,-.20],'handR'],col:'sand'}]],
  pose:{...GRIP},
  keys:[
   [0,{handL:{p:[.09,1.44,-.17],f:[0,-.6,-.8],n:[-.5,-.6,.6],pole:[.4,.6,.4]},handR:{p:[-.05,.98,-.19],f:[.8,.3,-.4],n:[0,-.2,-.98],pole:[-.6,-.3,-.7]},effR:0},0],
   [1.8,{handL:{p:[.10,1.55,-.15],f:[0,-.6,-.8],n:[-.5,-.6,.6],pole:[.4,.6,.4]},handR:{p:[.0,1.10,-.20],f:[.8,.4,-.3],n:[0,-.2,-.98],pole:[-.6,-.3,-.7]},effR:-1,effL:.5},1],
   [4.6,{handL:{p:[.10,1.55,-.15],f:[0,-.6,-.8],n:[-.5,-.6,.6],pole:[.4,.6,.4]},handR:{p:[.0,1.10,-.20],f:[.8,.4,-.3],n:[0,-.2,-.98],pole:[-.6,-.3,-.7]},effR:-1,effL:.5},2],
   [6.2,{handL:{p:[.09,1.44,-.17],f:[0,-.6,-.8],n:[-.5,-.6,.6],pole:[.4,.6,.4]},handR:{p:[-.05,.98,-.19],f:[.8,.3,-.4],n:[0,-.2,-.98],pole:[-.6,-.3,-.7]},effR:0},3]
  ]},

 'neck-median-nerve-glide':{base:'sit',yaw:15,pitch:6,side:true,
  pose:{shR:[0,88,0],elR:4,proR:0,finR:.1},
  keys:[
   [0,{cer:[0,0,0],head:[0,0,0],wrR:[0,0],effR:0},0],
   [1.5,{cer:[0,-28,0],head:[0,-6,0],wrR:[50,0],effR:-.5},1],
   [3.2,{cer:[0,24,0],head:[0,4,0],wrR:[-45,0],effR:-.3},2],
   [4.6,{cer:[0,-28,0],head:[0,-6,0],wrR:[50,0],effR:-.5},3],
   [6.0,{cer:[0,0,0],head:[0,0,0],wrR:[0,0],effR:0},0]
  ]},

 'neck-scm-stretch':{base:'sit',yaw:-18,pitch:6,side:true,frame:'head|C\\d|hum|chest',
  pose:{finL:.25},
  keys:[
   [0,{handL:{p:[-.05,.985,.125],f:[-.9,.4,-.05],n:[0,-.15,-.99],pole:[.5,-.8,.3]},cer:[0,0,0],head:[0,0,0],effR:0},0],
   [1.4,{handL:{p:[-.05,.985,.125],f:[-.9,.4,-.05],n:[0,-.15,-.99],pole:[.5,-.8,.3]},cer:[0,0,-40],head:[0,0,-8],effR:-.3},1],
   [2.8,{handL:{p:[-.05,.985,.125],f:[-.9,.4,-.05],n:[0,-.15,-.99],pole:[.5,-.8,.3]},cer:[-22,-6,-40],head:[-10,-2,-8],effR:-1},2],
   [5.4,{handL:{p:[-.05,.985,.125],f:[-.9,.4,-.05],n:[0,-.15,-.99],pole:[.5,-.8,.3]},cer:[-22,-6,-40],head:[-10,-2,-8],effR:-1},3],
   [6.8,{handL:{p:[-.05,.985,.125],f:[-.9,.4,-.05],n:[0,-.15,-.99],pole:[.5,-.8,.3]},cer:[0,0,0],head:[0,0,0],effR:0},3]
  ]},

 /* ---------- 5 extra exercises ---------- */
 'shoulder-wheel-turn':{base:'stand',yaw:-122,pitch:8,side:true,flow:true,
  props:[['wall',{at:[0,0,.44]}],['shoulderwheel',{name:'wheel',at:WHEEL_C}]],
  info:{name:'Shoulder wheel',region:'shoulder',goal:'Gently restores full overhead and circular movement of the shoulder.',steps:['Stand facing the shoulder wheel and hold the handle at the bottom.','Turn the wheel smoothly forward and up in a full circle.','Keep your trunk still and avoid shrugging your shoulder.','Continue slowly around to the bottom again.'],cautions:'Start with a smaller circle if the top of the arc pinches.',sets:2,reps:10,holdSeconds:0,perDay:2,muscles:['m_clavicular_part_of_deltoid_muscle','m_acromial_part_of_deltoid_muscle','m_supraspinatus_muscle','m_serratus_anterior_muscle'],equipment:['Shoulder wheel']},
  pose:{...GRIP},
  keys:[
   [0.0,{obj:{wheel:[...WHEEL_C,0,0,0]},handR:{p:wheelPt(0),f:[0.0, -0.48, 0.88],n:[0.0, -0.88, -0.48],pole:[-1,-.55,0]},effR:0.2},0],
   [0.6,{obj:{wheel:[...WHEEL_C,0,0,45]},handR:{p:wheelPt(45),f:[0.34, -0.34, 0.88],n:[-0.12, -0.94, -0.32],pole:[-1,-.55,0]},effR:0.4},1],
   [1.2,{obj:{wheel:[...WHEEL_C,0,0,90]},handR:{p:wheelPt(90),f:[0.48, -0.0, 0.88],n:[0.0, -1.0, 0.0],pole:[-1,-.55,0]},effR:0.6},1],
   [1.8,{obj:{wheel:[...WHEEL_C,0,0,135]},handR:{p:wheelPt(135),f:[0.34, 0.34, 0.88],n:[0.12, -0.94, 0.32],pole:[-1,-.55,0]},effR:0.8},2],
   [2.4,{obj:{wheel:[...WHEEL_C,0,0,180]},handR:{p:wheelPt(180),f:[0.0, 0.48, 0.88],n:[0.0, -0.88, 0.48],pole:[-1,-.55,0]},effR:1},2],
   [3.0,{obj:{wheel:[...WHEEL_C,0,0,225]},handR:{p:wheelPt(225),f:[-0.34, 0.34, 0.88],n:[-0.12, -0.94, 0.32],pole:[-1,-.55,0]},effR:0.85},3],
   [3.6,{obj:{wheel:[...WHEEL_C,0,0,270]},handR:{p:wheelPt(270),f:[-0.48, 0.0, 0.88],n:[0.0, -1.0, 0.0],pole:[-1,-.55,0]},effR:0.7},3],
   [4.2,{obj:{wheel:[...WHEEL_C,0,0,315]},handR:{p:wheelPt(315),f:[-0.34, -0.34, 0.88],n:[0.12, -0.94, -0.32],pole:[-1,-.55,0]},effR:0.4},3],
   [4.8,{obj:{wheel:[...WHEEL_C,0,0,360]},handR:{p:wheelPt(0),f:[-0.0, -0.48, 0.88],n:[0.0, -0.88, -0.48],pole:[-1,-.55,0]},effR:0.2},0]
  ]},

 'shoulder-overhead-pulley':{base:'sit',yaw:32,pitch:8,side:true,
  props:[['pulley',{at:[0,0,.40],h:2.05}],['rope',{pts:['handR',[-.20,1.975,.40],[.20,1.975,.40],'handL']}]],
  info:{name:'Overhead pulley raise',region:'shoulder',goal:'Uses the stronger arm to gently lift a stiff shoulder overhead.',steps:['Sit tall under the pulleys, holding one handle in each hand.','Pull downward with your good arm to raise the stiff arm overhead.','Let the lifted shoulder stay relaxed and pause at a comfortable height.','Slowly let your good arm rise to lower the stiff arm back down.'],cautions:'Do not shrug your shoulder toward your ear as the arm goes up.',sets:2,reps:10,holdSeconds:2,perDay:2,muscles:['m_clavicular_part_of_deltoid_muscle','m_supraspinatus_muscle','m_serratus_anterior_muscle'],equipment:['Overhead pulley']},
  pose:{...GRIP,pro:0},
  keys:[
   [0,{shR:[90,32,0],elR:85,shL:[90,108,0],elL:14,effL:.2,effR:.1},0],
   [1.8,{shR:[90,152,0],elR:10,shL:[90,22,0],elL:92,effL:.9,effR:.2},1],
   [2.8,{shR:[90,152,0],elR:10,shL:[90,22,0],elL:92,effL:.7,effR:.2},2],
   [4.8,{shR:[90,32,0],elR:85,shL:[90,108,0],elL:14,effL:.2,effR:.1},3]
  ]},

 'shoulder-stick-flexion':{base:'crook',yaw:82,pitch:15,
  props:[['wand',{hand:'both',len:.95}]],
  info:{name:'Lying stick overhead raise',region:'shoulder',goal:'Improves forward shoulder elevation while the back is supported on the floor.',steps:['Lie on your back with knees bent and hold a stick with both hands.','Keep your elbows straight and lift the stick up over your chest.','Continue lowering the stick behind your head as far as comfortable.','Hold briefly, then bring the stick slowly back to your thighs.'],cautions:'Keep your lower back relaxed against the floor; do not arch your ribs up.',sets:2,reps:10,holdSeconds:2,perDay:2,muscles:['m_clavicular_part_of_deltoid_muscle','m_serratus_anterior_muscle','m_latissimus_dorsi_muscle'],equipment:['Stick']},
  pose:{foot:{x:.02,z:.42},...GRIP,pro:75},
  keys:[
   [0,{sh:[90,16,0],el:8,eff:.1},0],
   [1.4,{sh:[90,92,0],el:8,eff:.6},1],
   [2.8,{sh:[90,164,0],el:8,eff:1},2],
   [4.0,{sh:[90,164,0],el:8,eff:1},3],
   [6.0,{sh:[90,16,0],el:8,eff:.1},3]
  ]},

 'shoulder-ball-on-wall-circles':{base:'stand',yaw:-118,pitch:8,side:true,flow:true,
  props:[['wall',{at:[0,0,.66]}],['smallball',{name:'ball',r:.09,col:'coral'}]],
  info:{name:'Ball circles on wall',region:'shoulder',goal:'Builds gentle rotator cuff and shoulder blade control with light pressure on a wall.',steps:['Stand facing a wall and pin a small ball against it with your palm at shoulder height.','Press lightly into the ball to keep your shoulder blade steady.','Roll the ball in slow, small circles without shrugging.','Reverse direction after half your repetitions.'],cautions:'Keep your elbow slightly bent and your neck relaxed.',sets:2,reps:10,holdSeconds:0,perDay:2,muscles:['m_serratus_anterior_muscle','m_infraspinatus_muscle','m_supraspinatus_muscle','m_acromial_part_of_deltoid_muscle'],equipment:['Small ball','Wall']},
  pose:{finR:.12,girR:[-4,4],root:{pitch:3,y:-.035},footL:{x:.03,z:.16},footR:{x:.04,z:-.08}},
  keys:[
   [0,{obj:{ball:[-.18,1.46,.57]},handR:{p:[-.18,1.46,.475],f:[0,.92,.39],n:[0,-.39,.92],pole:[-.4,-1,-.3]},effR:.4},0],
   [1.0,{obj:{ball:[-.29,1.36,.57]},handR:{p:[-.29,1.36,.475],f:[0,.92,.39],n:[0,-.39,.92],pole:[-.4,-1,-.3]},effR:.8},1],
   [2.0,{obj:{ball:[-.18,1.26,.57]},handR:{p:[-.18,1.26,.475],f:[0,.92,.39],n:[0,-.39,.92],pole:[-.4,-1,-.3]},effR:1},2],
   [3.0,{obj:{ball:[-.07,1.36,.57]},handR:{p:[-.07,1.36,.475],f:[0,.92,.39],n:[0,-.39,.92],pole:[-.4,-1,-.3]},effR:.8},2],
   [4.0,{obj:{ball:[-.18,1.46,.57]},handR:{p:[-.18,1.46,.475],f:[0,.92,.39],n:[0,-.39,.92],pole:[-.4,-1,-.3]},effR:.4},3]
  ]},

 'shoulder-pegboard':{base:'stand',yaw:-45,pitch:22,side:true,
  props:[['table',{at:[0,0,.36],w:.85,d:.45,h:.90}],['pegboard',{at:[0,.90,.33]}]],
  info:{name:'Pegboard reach',region:'shoulder',goal:'Trains smooth shoulder reaching and fine hand placement across a tabletop.',steps:['Stand tall in front of a pegboard on a table.','Reach forward with your arm to grasp a peg cleanly.','Lift the peg smoothly and move it across to another hole.','Set the peg down with control and return your arm.'],cautions:'Move from your shoulder rather than leaning your trunk forward.',sets:2,reps:8,holdSeconds:0,perDay:2,muscles:['m_clavicular_part_of_deltoid_muscle','m_supraspinatus_muscle','m_serratus_anterior_muscle'],equipment:['Peg board','Table']},
  pose:{finR:[.4,.4,.6,.7],thR:[.5,.4,.2]},
  keys:[
   [0,{handR:{p:[-.24,1.08,.14],f:[0,.2,.98],n:[0,-1,0],pole:[-.5,-1,-.4]},effR:.15},0],
   [1.2,{handR:{p:[-.12,.99,.26],f:[0,-.2,.98],n:[0,-1,0],pole:[-.5,-1,-.4]},effR:.7},1],
   [2.2,{handR:{p:[-.03,1.10,.33],f:[0,-.1,.99],n:[0,-1,0],pole:[-.5,-1,-.4]},effR:1},2],
   [3.2,{handR:{p:[.02,.99,.35],f:[0,-.2,.98],n:[0,-1,0],pole:[-.5,-1,-.4]},effR:.8},3],
   [4.5,{handR:{p:[-.24,1.08,.14],f:[0,.2,.98],n:[0,-1,0],pole:[-.5,-1,-.4]},effR:.15},3]
  ]}
};
