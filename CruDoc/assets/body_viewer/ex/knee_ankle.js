/* Knee, ankle and foot exercises */
const CNT_H={p:[-.17,.965,.34],f:[0,0,1],n:[0,-1,0],pole:[-.35,-1,-.3]};
const WALL_H={p:[-.18,1.32,.43],f:[0,.9,.43],n:[0,-.43,.9],pole:[-.35,-1,-.2]};
const RAIL_H={p:[-.34,.94,.16],f:[0,0,1],n:[0,-1,0],pole:[-.5,-1,-.2]};

export default {
 'knee-quad-set':{base:'longsit',yaw:-78,pitch:12,side:true,frame:'fem|tib|tal|foot',
  props:[['towelroll',{at:[-.08,.035,.44],r:.035,len:.26}]],
  pose:{hipL:[93,6,2],knL:2,anL:[-10,0]},
  keys:[
   [0,{hipR:[98,4,2],knR:12,anR:[-12,0],effR:.05},0],
   [.9,{hipR:[93,4,2],knR:1,anR:[10,0],effR:.95},1],
   [2.6,{hipR:[93,4,2],knR:1,anR:[10,0],effR:1},2],
   [4.2,{hipR:[98,4,2],knR:12,anR:[-12,0],effR:.05},3]
  ]},

 'knee-straight-leg-raise':{base:'supine',yaw:-84,pitch:12,side:true,
  pose:{hipL:[46,4,0],knL:92,anL:[-40,0]},
  keys:[
   [0,{hipR:[0,4,2],knR:4,anR:[-16,0],effR:.05},0],
   [.7,{hipR:[0,4,2],knR:0,anR:[10,0],effR:.8},1],
   [2.2,{hipR:[44,4,2],knR:0,anR:[10,0],effR:1},2],
   [2.9,{hipR:[44,4,2],knR:0,anR:[10,0],effR:.95},2],
   [4.8,{hipR:[0,4,2],knR:4,anR:[-16,0],effR:.05},3]
  ]},

 'knee-heel-slide':{base:'supine',yaw:-84,pitch:12,side:true,
  pose:{hipL:[0,4,4],knL:2,anL:[-20,0]},
  keys:[
   [0,{hipR:[0,4,2],knR:2,anR:[-20,0],effR:.1},0],
   [.9,{hipR:[24,4,2],knR:50,anR:[-28,0],effR:.4},1],
   [1.8,{hipR:[48,4,2],knR:100,anR:[-38,0],effR:.5},2],
   [2.6,{hipR:[48,4,2],knR:100,anR:[-38,0],effR:.4},2],
   [3.5,{hipR:[24,4,2],knR:50,anR:[-28,0],effR:.25},3],
   [4.4,{hipR:[0,4,2],knR:2,anR:[-20,0],effR:.1},3]
  ]},

 'knee-mini-squat':{base:'stand',yaw:55,pitch:8,
  props:[['table',{at:[0,0,.52],h:.95,w:.95,d:.45}]],
  pose:{foot:{x:.08,yaw:6},hand:CNT_H},
  keys:[
   [0,{eff:.1},0],
   [1.6,{root:{y:-.13,z:-.12,pitch:16},tho:[-6,0,0],cer:[-8,0,0],eff:1},1],
   [2.4,{root:{y:-.13,z:-.12,pitch:16},tho:[-6,0,0],cer:[-8,0,0],eff:1},2],
   [4.2,{eff:.1},3]
  ]},

 'knee-step-up':{base:'stand',yaw:65,pitch:8,alt:true,
  props:[['step',{at:[0,0,.35],h:.15,w:.72,d:.34}],['bars',{at:[0,0,.22],w:.68,len:1.0,h:.92}]],
  pose:{foot:{x:.03},shL:[0,10,0],elL:18},
  keys:[
   [0,{handR:RAIL_H,effR:.1,effL:.05},0],
   [1.2,{root:{y:-.03,z:.14,pitch:10},footR:{x:.03,y:.15,z:.34},footL:{x:.03,y:0,z:0,heel:14},handR:{...RAIL_H,p:[-.34,.94,.26]},effR:.9,effL:.3},1],
   [2.4,{root:{y:.14,z:.34,pitch:2},footR:{x:.03,y:.15,z:.34},footL:{x:.03,y:.15,z:.34},handR:{...RAIL_H,p:[-.34,1.06,.38]},effR:1,effL:.4},1],
   [3.6,{root:{y:-.03,z:.14,pitch:10},footR:{x:.03,y:0,z:0},footL:{x:.03,y:.15,z:.34},handR:{...RAIL_H,p:[-.34,.94,.26]},effR:.6,effL:.8},2],
   [4.8,{handR:RAIL_H,effR:.1,effL:.05},3]
  ]},

 'knee-hamstring-stretch':{base:'sit',yaw:-75,pitch:8,side:true,
  pose:{root:{z:.10},footL:{x:.04,z:.36},footR:{x:.02,y:0,z:.80,heel:-22},sh:[44,24,0],el:60,pro:70},
  keys:[
   [0,{lum:[-4,0,0],tho:[-4,0,0],effR:-.1},0],
   [1.8,{root:{z:.10,pitch:32},lum:[-6,0,0],tho:[-4,0,0],cer:[-12,0,0],effR:-1},1],
   [4.6,{root:{z:.10,pitch:32},lum:[-6,0,0],tho:[-4,0,0],cer:[-12,0,0],effR:-1},2],
   [6.2,{lum:[-4,0,0],tho:[-4,0,0],effR:-.1},3]
  ]},

 'ankle-alphabet':{base:'plinthsit',yaw:-35,pitch:12,side:true,flow:true,frame:'tib|tal|foot|toe|hal',
  pose:{hipL:[86,4,0],knL:86,anL:[-10,0],hipR:[84,2,0],knR:68},
  keys:[
   [0,{anR:[0,0],effR:.2},0],
   [.8,{anR:[22,18],toeR:10,halR:10,effR:.6},1],
   [1.6,{anR:[-34,-18],toeR:-6,halR:-6,effR:.6},1],
   [2.4,{anR:[20,-18],toeR:8,halR:8,effR:.6},2],
   [3.2,{anR:[-6,24],toeR:0,halR:0,effR:.6},2],
   [4.0,{anR:[-32,14],toeR:-6,halR:-6,effR:.5},3],
   [4.8,{anR:[0,0],effR:.2},3]
  ]},

 'ankle-calf-raise':{base:'stand',yaw:75,pitch:8,
  props:[['table',{at:[0,0,.52],h:.95,w:.95,d:.45}]],
  pose:{hand:CNT_H},
  keys:[
   [0,{foot:{x:.02},eff:.1},0],
   [1.6,{root:{y:.056},foot:{x:.02,heel:44},eff:1},1],
   [2.4,{root:{y:.056},foot:{x:.02,heel:44},eff:1},2],
   [4.4,{foot:{x:.02},eff:.15},3]
  ]},

 'ankle-calf-stretch':{base:'stand',yaw:-85,pitch:8,side:true,
  props:[['wall',{at:[0,0,.45]}]],
  pose:{hand:WALL_H},
  keys:[
   [0,{foot:{x:.02,z:.06},effR:-.05},0],
   [1.4,{root:{y:-.09,z:.06,pitch:12},footR:{x:.02,z:-.22},footL:{x:.02,z:.18},effR:-.5},1],
   [2.6,{root:{y:-.12,z:.12,pitch:18},footR:{x:.02,z:-.24},footL:{x:.02,z:.18},effR:-1},2],
   [5.4,{root:{y:-.12,z:.12,pitch:18},footR:{x:.02,z:-.24},footL:{x:.02,z:.18},effR:-1},2],
   [6.8,{foot:{x:.02,z:.06},effR:-.05},3]
  ]},

 'foot-towel-scrunch':{base:'sit',yaw:-45,pitch:14,side:true,frame:'tib|tal|foot|toe|hal',
  props:[['flattowel',{at:[-.08,0,.42],w:.26,d:.36}]],
  pose:{footL:{x:.06,z:.30},footR:{x:.01,y:.01,z:.40}},
  keys:[
   [0,{toeR:2,halR:2,effR:.1},0],
   [1.2,{toeR:-42,halR:-32,effR:1},1],
   [2.0,{toeR:-42,halR:-32,effR:1},1],
   [3.2,{toeR:4,halR:4,effR:.1},2]
  ]},

 'foot-plantar-fascia-stretch':{base:'sit',yaw:25,pitch:12,side:true,
  pose:{footL:{x:.04,z:.36},footR:null,hipR:[100,28,56],knR:92,anR:[-10,-10],shR:[58,20,0],elR:55,proR:70},
  keys:[
   [0,{root:{pitch:18},tho:[12,0,0],toeR:0,halR:0,handL:{p:[.13,.53,.35],f:[-.2,-.3,.9],n:[-.7,-.7,-.2],pole:[.45,-.6,-.2]},effR:-.1},0],
   [1.6,{root:{pitch:18},tho:[12,0,0],toeR:38,halR:38,handL:{p:[.14,.55,.37],f:[-.2,-.2,.95],n:[-.7,-.7,-.2],pole:[.45,-.5,-.2]},effR:-1},1],
   [4.4,{root:{pitch:18},tho:[12,0,0],toeR:38,halR:38,handL:{p:[.14,.55,.37],f:[-.2,-.2,.95],n:[-.7,-.7,-.2],pole:[.45,-.5,-.2]},effR:-1},2],
   [5.8,{root:{pitch:18},tho:[12,0,0],toeR:0,halR:0,handL:{p:[.13,.53,.35],f:[-.2,-.3,.9],n:[-.7,-.7,-.2],pole:[.45,-.6,-.2]},effR:-.1},2]
  ]},

 'ankle-heel-raise':{base:'stand',yaw:-70,pitch:8,
  props:[['chair',{at:[0,0,.52]}]],
  pose:{hand:{p:[-.16,.985,.31],f:[0,0,1],n:[0,-1,0],pole:[-.35,-1,-.3]}},
  keys:[
   [0,{foot:{x:.02},eff:.1},0],
   [1.6,{root:{y:.056},foot:{x:.02,heel:44},eff:1},1],
   [2.5,{root:{y:.056},foot:{x:.02,heel:44},eff:1},2],
   [4.5,{foot:{x:.02},eff:.15},3]
  ]},

 'ankle-inversion-band':{base:'sit',yaw:-30,pitch:14,side:true,frame:'tib|tal|foot|toe|hal',
  props:[['anchorpost',{at:[-.55,0,.44]}],['band',{pts:[[-.55,.08,.44],'footR'],slack0:.48}]],
  pose:{footL:{x:.06,z:.34},footR:null,hipR:[88,0,0],knR:58},
  keys:[
   [0,{anR:[-12,-14],effR:.1},0],
   [.6,{anR:[-12,-14],effR:.2},1],
   [2.0,{anR:[-10,36],effR:1},2],
   [2.5,{anR:[-10,36],effR:.9},2],
   [4.2,{anR:[-12,-14],effR:.1},3]
  ]},

 'ankle-eversion-band':{base:'sit',yaw:-30,pitch:14,side:true,frame:'tib|tal|foot|toe|hal',
  props:[['anchorpost',{at:[.45,0,.44]}],['band',{pts:[[.45,.08,.44],'footR'],slack0:.54}]],
  pose:{footL:{x:.10,z:.30},footR:null,hipR:[88,0,0],knR:58},
  keys:[
   [0,{anR:[-10,14],effR:.1},0],
   [.6,{anR:[-10,14],effR:.2},1],
   [2.0,{anR:[-10,-24],effR:1},2],
   [2.5,{anR:[-10,-24],effR:.9},2],
   [4.2,{anR:[-10,14],effR:.1},3]
  ]},

 'foot-toe-spread':{base:'sit',yaw:-35,pitch:16,side:true,frame:'tib|tal|foot|toe|hal',
  pose:{footL:{x:.04,z:.34},footR:{x:.02,z:.42}},
  keys:[
   [0,{toeR:0,halR:0,effR:.05},0],
   [1.2,{toeR:12,halR:14,effR:1},1],
   [3.0,{toeR:12,halR:14,effR:1},2],
   [4.2,{toeR:0,halR:0,effR:.05},3]
  ]},

 'knee-terminal-extension':{base:'stand',yaw:-80,pitch:8,side:true,
  props:[['anchorpost',{at:[-.10,0,.62]}],['band',{pts:[[-.10,.48,.62],'thighR'],slack0:.62}]],
  pose:{footL:{x:.03,z:-.05},footR:{x:.03,z:.05},sh:[0,10,0],el:16},
  keys:[
   [0,{root:{y:-.055,z:-.01},effR:.15},0],
   [.8,{root:{y:-.055,z:-.01},effR:.25},1],
   [2.2,{root:{y:-.008,z:-.02},effR:1},2],
   [2.8,{root:{y:-.008,z:-.02},effR:.95},2],
   [4.4,{root:{y:-.055,z:-.01},effR:.15},3]
  ]},

 'knee-wall-sit':{base:'stand',yaw:70,pitch:8,
  props:[['wall',{at:[0,0,-.11],side:'back'}]],
  pose:{foot:{x:.04,z:.28},sh:[20,10,0],el:14},
  keys:[
   [0,{root:{y:-.06,z:-.04,pitch:-2},eff:.15},0],
   [1.8,{root:{y:-.34,z:-.04,pitch:-4},sh:[40,12,0],el:20,eff:1},1],
   [4.8,{root:{y:-.34,z:-.04,pitch:-4},sh:[40,12,0],el:20,eff:1},2],
   [6.6,{root:{y:-.06,z:-.04,pitch:-2},eff:.15},3]
  ]},

 'knee-prone-hamstring-curl':{base:'prone',yaw:-85,pitch:12,side:true,
  pose:{hipL:[0,3,0],knL:0,anL:[-52,0],hipR:[0,3,0]},
  keys:[
   [0,{knR:0,anR:[-52,0],effR:.1},0],
   [1.8,{knR:114,anR:[-16,0],effR:1},1],
   [2.5,{knR:114,anR:[-16,0],effR:.9},2],
   [4.5,{knR:0,anR:[-52,0],effR:.1},3]
  ]},

 'ankle-knee-to-wall':{base:'stand',yaw:-85,pitch:8,side:true,
  props:[['wall',{at:[0,0,.46]}]],
  pose:{hand:WALL_H,footR:{x:.03,z:.28},footL:{x:.03,z:-.12}},
  keys:[
   [0,{root:{y:-.06,z:.06,pitch:6},effR:-.1},0],
   [1.8,{root:{y:-.12,z:.16,pitch:12},footL:{x:.03,z:-.12,heel:16},effR:-1},1],
   [3.6,{root:{y:-.12,z:.16,pitch:12},footL:{x:.03,z:-.12,heel:16},effR:-1},3],
   [5.0,{root:{y:-.06,z:.06,pitch:6},effR:-.1},3]
  ]},

 'foot-short-foot':{base:'sit',yaw:55,pitch:14,side:true,frame:'tib|tal|foot|toe|hal',
  pose:{footL:{x:.06,z:.26},footR:{x:.02,z:.46}},
  keys:[
   [0,{anR:[0,0],toeR:0,halR:0,effR:.05},0],
   [1.4,{anR:[2,6],toeR:-2,halR:2,effR:1},1],
   [3.4,{anR:[2,6],toeR:-2,halR:2,effR:1},2],
   [4.6,{anR:[0,0],toeR:0,halR:0,effR:.05},3]
  ]},

 'knee-static-lunge':{base:'stand',yaw:-80,pitch:8,side:true,
  props:[['table',{at:[0,0,.58],h:.96,w:.95,d:.45}]],
  pose:{hand:{p:[-.17,.975,.39],f:[0,0,1],n:[0,-1,0],pole:[-.35,-1,-.3]},footR:{x:.03,z:.26}},
  keys:[
   [0,{root:{y:-.07,z:-.01,pitch:2},footL:{x:.03,z:-.28,heel:36},effR:.15,effL:.1},0],
   [1.8,{root:{y:-.28,z:-.01,pitch:4},footL:{x:.03,z:-.28,heel:60},effR:1,effL:.75},1],
   [2.5,{root:{y:-.28,z:-.01,pitch:4},footL:{x:.03,z:-.28,heel:60},effR:1,effL:.75},2],
   [4.4,{root:{y:-.07,z:-.01,pitch:2},footL:{x:.03,z:-.28,heel:36},effR:.15,effL:.1},3]
  ]},

 'knee-step-down':{base:'stand',yaw:-65,pitch:8,side:true,
  props:[['step',{at:[0,0,0],h:.15,w:.72,d:.34}],['bars',{at:[0,0,.12],w:.68,len:1.0,h:1.06}]],
  pose:{footR:{x:.03,y:.15,z:0},handR:{p:[-.34,1.075,.18],f:[0,0,1],n:[0,-1,0],pole:[-.5,-1,-.2]},shL:[0,10,0],elL:18},
  keys:[
   [0,{root:{y:.14,z:0,pitch:2},footL:{x:.03,y:.15,z:.08},effR:.15},0],
   [2.0,{root:{y:-.01,z:.04,pitch:10},footL:{x:.03,y:0,z:.20,heel:-16},effR:1},1],
   [2.6,{root:{y:-.01,z:.04,pitch:10},footL:{x:.03,y:0,z:.20,heel:-16},effR:.95},2],
   [4.5,{root:{y:.14,z:0,pitch:2},footL:{x:.03,y:.15,z:.08},effR:.15},3]
  ]},

 'knee-quad-stretch-standing':{base:'stand',yaw:-85,pitch:8,side:true,
  props:[['table',{at:[0,0,.50],h:.95,w:.95,d:.45}]],
  pose:{handL:{p:[.17,.965,.33],f:[0,0,1],n:[0,-1,0],pole:[.35,-1,-.3]},footL:{x:.02,z:0},footR:null},
  keys:[
   [0,{root:{pitch:0},tho:[0,0,0],girR:[0,0],hipR:[0,0,0],knR:0,anR:[0,0],handR:{p:[-.24,.84,.02],f:[0,-1,0],n:[1,0,0],pole:[-.35,.1,-1]},effR:-.05},0],
   [1.0,{root:{pitch:-2},tho:[-2,0,0],girR:[-10,-8],hipR:[-2,0,0],knR:76,anR:[-16,0],handR:{p:[-.16,.84,-.12],f:[-.2,-1,0],n:[1,0,0],pole:[-.35,.2,-1]},effR:-.4},1],
   [2.0,{root:{pitch:-3},tho:[-4,0,0],girR:[-18,-14],hipR:[-2,0,0],knR:144,anR:[-38,0],handR:{p:[-.10,.80,-.23],f:[-.2,-.8,.5],n:[1,0,0],pole:[-.3,.3,-1]},effR:-1},2],
   [4.8,{root:{pitch:-3},tho:[-4,0,0],girR:[-18,-14],hipR:[-2,0,0],knR:144,anR:[-38,0],handR:{p:[-.10,.80,-.23],f:[-.2,-.8,.5],n:[1,0,0],pole:[-.3,.3,-1]},effR:-1},3],
   [5.8,{root:{pitch:-2},tho:[-2,0,0],girR:[-10,-8],hipR:[-2,0,0],knR:76,anR:[-16,0],handR:{p:[-.16,.84,-.12],f:[-.2,-1,0],n:[1,0,0],pole:[-.35,.2,-1]},effR:-.4},3],
   [6.8,{root:{pitch:0},tho:[0,0,0],girR:[0,0],hipR:[0,0,0],knR:0,anR:[0,0],handR:{p:[-.24,.84,.02],f:[0,-1,0],n:[1,0,0],pole:[-.35,.1,-1]},effR:-.05},3]
  ]},

 'ankle-single-heel-raise':{base:'stand',yaw:-75,pitch:8,side:true,
  props:[['table',{at:[0,0,.52],h:.95,w:.95,d:.45}]],
  pose:{hand:CNT_H,footL:null,hipL:[-6,0,0],knL:72,anL:[-18,0]},
  keys:[
   [0,{footR:{x:.01,z:0},effR:.1},0],
   [1.6,{root:{y:.058},footR:{x:.01,z:0,heel:45},effR:1},1],
   [2.4,{root:{y:.058},footR:{x:.01,z:0,heel:45},effR:1},2],
   [4.4,{footR:{x:.01,z:0},effR:.15},3]
  ]},

 'ankle-heel-and-toe-walk':{base:'stand',yaw:-75,pitch:8,ground:'auto',on:'all',surf:0,
  props:[['wall',{at:[.40,0,0],ry:90,w:2.2}]],
  pose:{foot:null,sh:[0,12,0],el:18,shL:[0,28,20],elL:55},
  keys:[
   [0,{root:{z:-.30},hipR:[16,0,0],knR:2,anR:[22,0],toeR:12,halR:14,hipL:[-12,0,0],knL:6,anL:[18,0],toeL:12,halL:14,eff:.4},0],
   [.9,{root:{z:0},hipR:[-12,0,0],knR:6,anR:[18,0],toeR:12,halR:14,hipL:[16,0,0],knL:2,anL:[22,0],toeL:12,halL:14,eff:.8},0],
   [1.8,{root:{z:.28},hipR:[16,0,0],knR:2,anR:[22,0],toeR:12,halR:14,hipL:[-12,0,0],knL:6,anL:[18,0],toeL:12,halL:14,eff:.8},0],
   [2.8,{root:{z:.28,yaw:180},hip:[0,0,0],kn:4,an:[-38,0],toe:22,hal:22,shR:[0,28,20],elR:55,shL:[0,12,0],elL:18,eff:.6},1],
   [3.7,{root:{z:0,yaw:180},hipR:[14,0,0],knR:6,anR:[-42,0],toeR:22,halR:22,hipL:[-10,0,0],knL:8,anL:[-36,0],toeL:22,halL:22,shR:[0,28,20],elR:55,shL:[0,12,0],elL:18,eff:1},1],
   [4.6,{root:{z:-.28,yaw:180},hipR:[-10,0,0],knR:8,anR:[-36,0],toeR:22,halR:22,hipL:[14,0,0],knL:6,anL:[-42,0],toeL:22,halL:22,shR:[0,28,20],elR:55,shL:[0,12,0],elL:18,eff:1},2],
   [5.6,{root:{z:-.30,yaw:0},hip:[0,0,0],kn:2,an:[0,0],eff:.1},3],
   [6.4,{root:{z:-.30},hipR:[16,0,0],knR:2,anR:[22,0],toeR:12,halR:14,hipL:[-12,0,0],knL:6,anL:[18,0],toeL:12,halL:14,eff:.4},0]
  ]},

 'knee-single-leg-sit-to-stand':{base:'stand',yaw:-75,pitch:8,side:true,
  props:[['chair',{at:[0,0,-.08]}],['table',{at:[0,0,.58],h:.94,w:.95,d:.45}]],
  pose:{footR:{x:.02,z:.30},footL:null,hand:{p:[-.18,.955,.40],f:[0,0,1],n:[0,-1,0],pole:[-.35,-1,-.3]}},
  keys:[
   [0,{root:{y:-.42,z:-.04,pitch:6},hipL:[92,2,0],knL:20,anL:[10,0],effR:.1},0],
   [.9,{root:{y:-.34,z:.10,pitch:26},hipL:[108,2,0],knL:84,anL:[15,0],effR:.9},1],
   [2.0,{root:{y:0,z:.28,pitch:4},hipL:[36,2,0],knL:108,anL:[-10,0],effR:1},1],
   [2.6,{root:{y:0,z:.28,pitch:4},hipL:[36,2,0],knL:108,anL:[-10,0],effR:.85},1],
   [3.8,{root:{y:-.34,z:.10,pitch:26},hipL:[108,2,0],knL:84,anL:[15,0],effR:.7},2],
   [4.8,{root:{y:-.42,z:-.04,pitch:6},hipL:[92,2,0],knL:20,anL:[10,0],effR:.1},3]
  ]},

 'ankle-plantarflexion-band':{base:'longsit',yaw:-78,pitch:12,side:true,
  props:[['band',{pts:['handR','footR','handL'],slack0:.95}]],
  pose:{hipL:[92,6,2],knL:2,anL:[-12,0],hipR:[93,4,2],knR:2,sh:[72,28,0],el:66,pro:20,fin:.82,th:[.6,.5,0]},
  keys:[
   [0,{anR:[22,0],toeR:4,halR:4,effR:.15},0],
   [.6,{anR:[22,0],toeR:4,halR:4,effR:.25},1],
   [2.0,{anR:[-44,0],toeR:-12,halR:-12,effR:1},2],
   [2.6,{anR:[-44,0],toeR:-12,halR:-12,effR:.9},2],
   [4.2,{anR:[22,0],toeR:4,halR:4,effR:.15},3]
  ]},

 'ankle-dorsiflexion-band':{base:'longsit',yaw:-78,pitch:12,side:true,
  props:[['anchorpost',{at:[-.12,0,1.35]}],['band',{pts:[[-.12,.08,1.35],'footR'],slack0:.55}]],
  pose:{hipL:[92,6,2],knL:2,anL:[-12,0],hipR:[93,4,2],knR:2},
  keys:[
   [0,{anR:[-34,0],toeR:-6,halR:-6,effR:.1},0],
   [.6,{anR:[-34,0],toeR:-6,halR:-6,effR:.2},1],
   [2.0,{anR:[26,0],toeR:6,halR:6,effR:1},2],
   [2.6,{anR:[26,0],toeR:6,halR:6,effR:.9},2],
   [4.2,{anR:[-34,0],toeR:-6,halR:-6,effR:.1},3]
  ]},

 'knee-standing-hamstring-curl':{base:'stand',yaw:-85,pitch:8,side:true,
  props:[['table',{at:[0,0,.52],h:.95,w:.95,d:.45}],['band',{pts:[[-.08,.12,.52],'ankleR'],slack0:.58}]],
  pose:{hand:CNT_H,footL:{x:.02,z:0},footR:null,hipR:[0,0,0]},
  keys:[
   [0,{knR:0,anR:[0,0],effR:.1},0],
   [1.6,{knR:108,anR:[-20,0],effR:1},1],
   [2.2,{knR:108,anR:[-20,0],effR:.95},2],
   [4.0,{knR:0,anR:[0,0],effR:.15},3]
  ]},

 'knee-static-bike':{base:'stand',yaw:-78,pitch:8,flow:true,
  info:{name:'Stationary cycling',region:'knee',goal:'Moves the knee smoothly through an easy range with gentle quadriceps and hamstring work.',steps:['Adjust the seat so your knee stays slightly bent at the bottom of the stroke.','Sit upright and rest your hands lightly on the handlebars.','Pedal smoothly at a steady, comfortable pace.','Keep your knees tracking straight ahead.'],cautions:'Lower the resistance or raise the seat if you feel pain at the front of the knee.',sets:1,reps:20,holdSeconds:0,perDay:1,muscles:['m_rectus_femoris_muscle','m_vastus_lateralis_muscle','m_vastus_medialis_muscle','m_semitendinosus_muscle'],equipment:['Exercise bike']},
  props:[['bike',{at:[0,0,0]}]],
  pose:{root:{y:-.10,z:-.20,pitch:20},tho:[-6,0,0],cer:[-10,0,0],hand:{p:[-.18,1.07,.42],f:[0,-.6,.8],n:[0,-.8,-.6],pole:[-.3,-1,-.4]},fin:.82,th:[.6,.5,0]},
  keys:[
   [0,{obj:{crank:[0]},footR:{x:.04,y:.47,z:.10},footL:{x:.04,y:.13,z:.10},eff:.6},0],
   [.6,{obj:{crank:[90]},footR:{x:.04,y:.30,z:.27},footL:{x:.04,y:.30,z:-.07},eff:.85},2],
   [1.2,{obj:{crank:[180]},footR:{x:.04,y:.13,z:.10},footL:{x:.04,y:.47,z:.10},eff:.6},1],
   [1.8,{obj:{crank:[270]},footR:{x:.04,y:.30,z:-.07},footL:{x:.04,y:.30,z:.27},eff:.85},3],
   [2.4,{obj:{crank:[360]},footR:{x:.04,y:.47,z:.10},footL:{x:.04,y:.13,z:.10},eff:.6},0]
  ]},

 'ankle-wobble-board':{base:'stand',yaw:75,pitch:12,flow:true,
  info:{name:'Wobble board balance',region:'ankleFoot',goal:'Trains ankle stability and quick balance reactions in all directions.',steps:['Stand with feet hip-width apart on the wobble board, holding a counter lightly.','Keep your knees soft and tilt the board slowly forward and back.','Circle the edge smoothly from side to side with control.','Return to level and pause.'],cautions:'Keep a sturdy counter within easy reach so you can steady yourself.',sets:2,reps:8,holdSeconds:0,perDay:1,muscles:['m_fibularis_longus_muscle','m_tibialis_anterior_muscle','m_soleus_muscle','m_tibialis_posterior_muscle'],equipment:['Wobble board','Table']},
  props:[['wobble',{name:'board',at:[0,0,0]}],['table',{at:[0,0,.52],h:.98,w:.95,d:.45}]],
  pose:{hand:{p:[-.17,.995,.34],f:[0,0,1],n:[0,-1,0],pole:[-.35,-1,-.3]}},
  keys:[
   [0,{root:{y:.06},obj:{board:[0,0,0,0,0,0]},footR:{x:.05,y:.08,z:0},footL:{x:.05,y:.08,z:0},eff:.3},0],
   [1.0,{root:{y:.06,pitch:4},obj:{board:[0,0,0,12,0,0]},footR:{x:.05,y:.08,z:0,pitch:12},footL:{x:.05,y:.08,z:0,pitch:12},eff:.8},1],
   [2.0,{root:{y:.05,roll:-3},obj:{board:[0,0,0,0,0,12]},footR:{x:.05,y:.055,z:0,roll:12},footL:{x:.05,y:.105,z:0,roll:-12},eff:.9},2],
   [3.0,{root:{y:.06,pitch:-2},obj:{board:[0,0,0,-12,0,0]},footR:{x:.05,y:.08,z:0,pitch:-12},footL:{x:.05,y:.08,z:0,pitch:-12},eff:.8},1],
   [4.0,{root:{y:.05,roll:3},obj:{board:[0,0,0,0,0,-12]},footR:{x:.05,y:.105,z:0,roll:-12},footL:{x:.05,y:.055,z:0,roll:12},eff:.9},2],
   [5.0,{root:{y:.06},obj:{board:[0,0,0,0,0,0]},footR:{x:.05,y:.08,z:0},footL:{x:.05,y:.08,z:0},eff:.3},3]
  ]},

 'knee-quad-foam-roll':{base:'elbowplank',yaw:-85,pitch:10,flow:true,
  info:{name:'Quadriceps foam roll',region:'knee',goal:'Eases tightness along the front of the thigh.',steps:['Rest on your forearms with the foam roller across the front of your thighs.','Keep your core braced so your lower back does not sag.','Roll slowly back and forth from just above the knees to the hips.','Pause briefly on any tender spot, then finish.'],cautions:'Avoid rolling directly over the kneecap.',sets:1,reps:8,holdSeconds:0,perDay:1,muscles:['m_rectus_femoris_muscle','m_vastus_lateralis_muscle','m_vastus_medialis_muscle'],equipment:['Foam roller','Mat']},
  props:[['roller',{name:'roll',at:[0,0,-.30],r:.075,len:.80}]],
  pose:{foot:null,hip:[0,2,0],kn:8,an:[-40,0],cer:[-8,0,0],head:[-4,0,0]},
  keys:[
   [0,{root:{y:-.60,z:-.08,pitch:86},hand:{p:[-.17,.035,.74],f:[0,0,1],n:[0,-1,0],pole:[-.1,-1,-.6]},obj:{roll:[0,0,-.30,0,0,0]},eff:-.4},0],
   [1.5,{root:{y:-.59,z:-.24,pitch:86},hand:{p:[-.17,.035,.74],f:[0,0,1],n:[0,-1,0],pole:[-.1,-1,-.6]},obj:{roll:[0,0,-.30,0,0,0]},eff:-.8},1],
   [3.0,{root:{y:-.60,z:.06,pitch:86},hand:{p:[-.17,.035,.74],f:[0,0,1],n:[0,-1,0],pole:[-.1,-1,-.6]},obj:{roll:[0,0,-.30,0,0,0]},eff:-.9},2],
   [4.5,{root:{y:-.60,z:-.08,pitch:86},hand:{p:[-.17,.035,.74],f:[0,0,1],n:[0,-1,0],pole:[-.1,-1,-.6]},obj:{roll:[0,0,-.30,0,0,0]},eff:-.4},3]
  ]},

 'ball-wall-squat':{base:'stand',yaw:65,pitch:8,
  info:{name:'Ball wall squat',region:'knee',goal:'Builds thigh and hip strength while the ball supports your back.',steps:['Stand with feet shoulder-width apart and a big exercise ball between your low back and the wall.','Bend your knees smoothly to roll down the wall.','Keep your knees in line with your toes and pause briefly.','Push through your heels to roll back up.'],cautions:'Stop before your knees feel pinched or your heels lift.',sets:2,reps:10,holdSeconds:2,perDay:1,muscles:['m_vastus_medialis_muscle','m_vastus_lateralis_muscle','m_rectus_femoris_muscle','m_gluteus_maximus_muscle'],equipment:['Exercise ball','Wall']},
  props:[['wall',{at:[0,0,-.58],side:'back'}],['ball',{name:'ball',r:.28,at:[0,.90,-.30]}]],
  pose:{foot:{x:.07,z:.24,yaw:6},sh:[16,12,0],el:14},
  keys:[
   [0,{root:{y:-.02,z:.02,pitch:2},obj:{ball:[0,.90,-.30,0,0,0]},eff:.15},0],
   [1.8,{root:{y:-.30,z:.02,pitch:8},obj:{ball:[0,.68,-.30,45,0,0]},sh:[28,16,0],el:22,eff:1},1],
   [2.6,{root:{y:-.30,z:.02,pitch:8},obj:{ball:[0,.68,-.30,45,0,0]},sh:[28,16,0],el:22,eff:1},2],
   [4.4,{root:{y:-.02,z:.02,pitch:2},obj:{ball:[0,.90,-.30,0,0,0]},eff:.15},3]
  ]}
};
