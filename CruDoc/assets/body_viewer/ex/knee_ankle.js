/* Knee, ankle and foot exercises */
const CNT_H={p:[-.17,.965,.34],f:[0,0,1],n:[0,-1,0],pole:[-.35,-1,-.3]};
const WALL_H={p:[-.18,1.32,.43],f:[0,.9,.43],n:[0,-.43,.9],pole:[-.35,-1,-.2]};
const RAIL_H={p:[-.34,.94,.16],f:[0,0,1],n:[0,-1,0],pole:[-.5,-1,-.2]};

export default {
 'knee-quad-set':{base:'longsit',yaw:-78,pitch:12,side:true,frame:'fem|tib|tal|foot',
  props:[['towelroll',{at:[-.08,.028,.44],r:.028,len:.26}]],
  pose:{hand:{p:[-.23,.03,.05],f:[-.15,-.45,.9],n:[0,-.9,-.45],pole:[-.4,.1,-1]},hipL:[93,6,2],knL:2,anL:[-10,0]},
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
  props:[['step',{at:[0,0,.35],h:.15,w:.72,d:.34}],['bars',{at:[0,0,.22],w:.68,len:1.0,h:1.0}]],
  pose:{foot:{x:.03,pole:[0,0,1]}},
  keys:[
   [0,{hand:{...RAIL_H,pole:[-.6,-.1,-1],p:[-.34,1.02,0.14]},effR:.1,effL:.05},0],
   [0.6,{root:{x:.05,roll:-2,y:-.022,z:.02,pitch:5},footR:{x:.03,y:0,z:0,heel:26,pole:[0,0,1]},hand:{...RAIL_H,pole:[-.6,-.1,-1],p:[-.34,1.02,0.15]},effL:.3},0],
   [1.32,{root:{x:.045,roll:-2,y:-.025,z:.05,pitch:7},footR:{x:.03,y:0.19,z:0.14,heel:10,pole:[0,0,1]},hand:{...RAIL_H,pole:[-.6,-.1,-1],p:[-.34,1.02,0.18]},cer:[8,0,0],effR:.3,effL:.4},1],
   [1.86,{root:{x:.02,y:-.03,z:.12,pitch:10},footR:{x:.03,y:0.15,z:0.34,heel:0,pole:[0,0,1]},footL:{x:.03,y:0,z:0,heel:6,pole:[0,0,1]},hand:{...RAIL_H,pole:[-.6,-.1,-1],p:[-.34,1.02,0.24]},cer:[8,0,0],effR:.7,effL:.4},1],
   [2.4,{root:{x:-.045,roll:2,y:.05,z:.21,pitch:11},footR:{x:.03,y:0.15,z:0.34,heel:0,pole:[0,0,1]},footL:{x:.03,y:0,z:0,heel:48,pole:[0,0,1]},hand:{...RAIL_H,pole:[-.6,-.1,-1],p:[-.34,1.02,0.33]},effR:1,effL:.2},1],
   [3.02,{root:{x:-.05,roll:2,y:.12,z:.32,pitch:6},footR:{x:.03,y:0.15,z:0.34,heel:0,pole:[0,0,1]},footL:{x:.03,y:0.19,z:0.2,heel:14,pole:[0,0,1]},hand:{...RAIL_H,pole:[-.6,-.1,-1],p:[-.34,1.02,0.36]},effR:1,effL:.3},1],
   [3.44,{root:{y:.14,z:.34,pitch:2},footR:{x:.03,y:0.15,z:0.34,heel:0,pole:[0,0,1]},footL:{x:.03,y:0.15,z:0.34,heel:0,pole:[0,0,1]},hand:{...RAIL_H,pole:[-.6,-.1,-1],p:[-.34,1.02,0.38]},effR:.7,effL:.6},1],
   [3.80,{root:{x:.05,roll:-2,y:.13,z:.33,pitch:4},footR:{x:.03,y:0.15,z:0.34,heel:0,pole:[0,0,1]},footL:{x:.03,y:0.15,z:0.34,heel:0,pole:[0,0,1]},hand:{...RAIL_H,pole:[-.6,-.1,-1],p:[-.34,1.02,0.36]},effR:.4,effL:.8},2],
   [4.28,{root:{x:.05,roll:-2,y:.09,z:.28,pitch:8},footR:{x:.03,y:0.2,z:0.15,heel:12,pole:[0,0,1]},footL:{x:.03,y:0.15,z:0.34,heel:0,pole:[0,0,1]},hand:{...RAIL_H,pole:[-.6,-.1,-1],p:[-.34,1.02,0.37]},cer:[12,0,0],effR:.3,effL:1},2],
   [4.76,{root:{x:.02,y:-.03,z:.15,pitch:10},footR:{x:.03,y:0,z:0,heel:10,pole:[0,0,1]},footL:{x:.03,y:0.15,z:0.34,heel:0,pole:[0,0,1]},hand:{...RAIL_H,pole:[-.6,-.1,-1],p:[-.34,1.02,0.28]},cer:[12,0,0],effR:.6,effL:.8},2],
   [5.34,{root:{x:-.05,roll:2,z:.06,pitch:7},footL:{x:.03,y:0.19,z:0.2,heel:14,pole:[0,0,1]},hand:{...RAIL_H,pole:[-.6,-.1,-1],p:[-.34,1.02,0.2]},effR:.5,effL:.3},3],
   [5.76,{root:{x:-.03,z:.02,pitch:4},footL:{x:.03,y:0.02,z:0.01,heel:8,pole:[0,0,1]},hand:{...RAIL_H,pole:[-.6,-.1,-1],p:[-.34,1.02,0.15]},effR:.3,effL:.2},3],
   [6.06,{hand:{...RAIL_H,pole:[-.6,-.1,-1],p:[-.34,1.02,0.14]},effR:.1,effL:.05},3]
  ]},

 'knee-hamstring-stretch':{base:'sit',yaw:-48,pitch:8,side:true,
  pose:{root:{z:.10},footL:{x:.04,z:.36},footR:{x:.02,y:0,z:.80,heel:-22},pro:70},
  keys:[
   [0,{handR:{p:[-.15,.52,.28],f:[0,0,1],n:[0,-1,0],pole:[-1,0,-.3]},handL:{p:[.15,.555,.29],f:[0,0,1],n:[0,-1,0],pole:[1,0,-.3]},lum:[-4,0,0],tho:[-4,0,0],effR:-.1},0],
   [1.8,{root:{z:.10,pitch:32},handR:{p:[-.15,.47,.43],f:[0,0,1],n:[0,-1,0],pole:[-1,0,-.3]},handL:{p:[.15,.555,.41],f:[0,0,1],n:[0,-1,0],pole:[1,0,-.3]},lum:[-6,0,0],tho:[-4,0,0],cer:[-12,0,0],effR:-1},1],
   [4.6,{root:{z:.10,pitch:32},handR:{p:[-.15,.47,.43],f:[0,0,1],n:[0,-1,0],pole:[-1,0,-.3]},handL:{p:[.15,.555,.41],f:[0,0,1],n:[0,-1,0],pole:[1,0,-.3]},lum:[-6,0,0],tho:[-4,0,0],cer:[-12,0,0],effR:-1},2],
   [6.2,{handR:{p:[-.15,.52,.28],f:[0,0,1],n:[0,-1,0],pole:[-1,0,-.3]},handL:{p:[.15,.555,.29],f:[0,0,1],n:[0,-1,0],pole:[1,0,-.3]},lum:[-4,0,0],tho:[-4,0,0],effR:-.1},3]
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
  props:[['wall',{at:[0,0,.60]}]],
  pose:{hand:{p:[-.18,1.31,.563],f:[0,.9,.43],n:[0,-.43,.9],pole:[-.35,-1,-.2]}},
  keys:[
   [0,{root:{x:0,y:-0.004,z:0.13,pitch:0},footR:{x:.02,z:0.13},footL:{x:.02,z:0.13},effR:-0.05},0],
   [0.45,{root:{x:0.05,y:-0.012,z:0.13,pitch:1},footR:{x:.02,z:0.12,y:0.0,heel:12},footL:{x:.02,z:0.13},effR:-0.05},0],
   [1.0,{root:{x:0.06,y:-0.04,z:0.13,pitch:4},footR:{x:.02,z:-0.06,y:0.06,heel:16},footL:{x:.02,z:0.13},effR:-0.1},1],
   [1.6,{root:{x:0.02,y:-0.075,z:0.09,pitch:9},footR:{x:.02,z:-0.23,y:0,heel:6},footL:{x:.02,z:0.13},effR:-0.3},1],
   [2.05,{root:{x:-0.03,y:-0.085,z:0.08,pitch:11},footR:{x:.02,z:-0.23},footL:{x:.02,z:0.2,y:0.045,heel:-4},effR:-0.35},1],
   [2.5,{root:{x:0,y:-0.085,z:0.11,pitch:13},footR:{x:.02,z:-0.23},footL:{x:.02,z:0.25},effR:-0.5},1],
   [3.8,{root:{x:0,y:-0.135,z:0.18,pitch:21},footR:{x:.02,z:-0.23},footL:{x:.02,z:0.25},effR:-1},2],
   [6.4,{root:{x:0,y:-0.135,z:0.18,pitch:21},footR:{x:.02,z:-0.23},footL:{x:.02,z:0.25},effR:-1},2],
   [7.3,{root:{x:0,y:-0.085,z:0.11,pitch:12},footR:{x:.02,z:-0.23},footL:{x:.02,z:0.25},effR:-0.4},3],
   [7.9,{root:{x:0.05,y:-0.075,z:0.11,pitch:9},footR:{x:.02,z:-0.23,y:0,heel:18},footL:{x:.02,z:0.25},effR:-0.2},3],
   [8.5,{root:{x:0.06,y:-0.04,z:0.15,pitch:4},footR:{x:.02,z:-0.02,y:0.06,heel:16},footL:{x:.02,z:0.25},effR:-0.1},3],
   [9.1,{root:{x:0.01,y:-0.03,z:0.17,pitch:2},footR:{x:.02,z:0.13},footL:{x:.02,z:0.25},effR:-0.05},3],
   [9.5,{root:{x:-0.04,y:-0.02,z:0.15,pitch:1},footR:{x:.02,z:0.13},footL:{x:.02,z:0.19,y:0.04,heel:0},effR:-0.05},3],
   [10.0,{root:{x:0,y:-0.004,z:0.13,pitch:0},footR:{x:.02,z:0.13},footL:{x:.02,z:0.13},effR:-0.05},3]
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
  props:[['wall',{at:[0,0,-.162],side:'back'}]],
  pose:{foot:{x:.04,z:.28},sh:[20,10,0],el:14},
  keys:[
   [0,{root:{y:-.06,z:-.04,pitch:0},eff:.15},0],
   [1.8,{root:{y:-.34,z:-.04,pitch:-1},sh:[40,12,0],el:20,eff:1},1],
   [4.8,{root:{y:-.34,z:-.04,pitch:-1},sh:[40,12,0],el:20,eff:1},2],
   [6.6,{root:{y:-.06,z:-.04,pitch:0},eff:.15},3]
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
  pose:{hand:{...WALL_H,p:[-.18,1.32,.418]},footR:{x:.03,z:.28},footL:{x:.03,z:-.12}},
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
   [0,{root:{y:.14,pitch:2},footL:{x:.03,y:0.15,z:0.08,heel:0,pole:[0,0,1]},effR:.15},0],
   [0.7,{root:{x:-.05,roll:2,y:.13,z:-.01,pitch:6},footL:{x:.03,y:0.17,z:0.13,heel:0,pole:[0,0,1]},cer:[10,0,0],effR:.4},0],
   [1.4,{root:{x:-.035,y:.045,z:-.02,pitch:11},footL:{x:.03,y:0.11,z:0.24,heel:-6,pole:[0,0,1]},cer:[10,0,0],shL:[70,22,0],elL:32,effR:.75},1],
   [2.3,{root:{x:-.035,y:-.02,z:-.02,pitch:15},footL:{x:.03,y:0,z:0.26,heel:-12,pole:[0,0,1]},tho:[-4,0,0],cer:[8,0,0],shL:[80,34,0],elL:40,effR:1},1],
   [2.8,{root:{x:-.035,y:-.02,z:-.02,pitch:15},footL:{x:.03,y:0,z:0.26,heel:-12,pole:[0,0,1]},tho:[-4,0,0],cer:[8,0,0],shL:[80,34,0],elL:40,effR:.95},2],
   [3.7,{root:{x:-.045,y:.062,z:-.01,pitch:10},footL:{x:.03,y:0.12,z:0.26,heel:-4,pole:[0,0,1]},cer:[8,0,0],shL:[70,22,0],elL:30,effR:.8},3],
   [4.4,{root:{x:-.035,roll:1,y:.135,pitch:4},footL:{x:.03,y:0.17,z:0.11,heel:0,pole:[0,0,1]},effR:.4},3],
   [4.9,{root:{y:.14,pitch:2},footL:{x:.03,y:0.15,z:0.08,heel:0,pole:[0,0,1]},effR:.15},3]
  ]},

 'knee-quad-stretch-standing':{base:'stand',yaw:-85,pitch:8,side:true,
  props:[['table',{at:[0,0,.50],h:.95,w:.95,d:.45}]],
  pose:{handL:{p:[.17,.965,.33],f:[0,0,1],n:[0,-1,0],pole:[.35,-1,-.3]},footL:{x:.02,z:0},footR:null},
  keys:[
   [0,{root:{pitch:0},tho:[0,0,0],girR:[0,0],hipR:[0,0,0],knR:4,anR:[0,0],handR:{p:[-.24,.84,.02],f:[0,-1,0],n:[1,0,0],pole:[-.35,.1,-1]},effR:-.05},0],
   [.6,{root:{x:.065,roll:-2},girR:[0,0],hipR:[14,3,0],knR:36,anR:[10,0],handR:{p:[-.20,.84,.0],f:[0,-1,0],n:[1,0,0],pole:[-.35,.1,-1]},effR:-.1},0],
   [1.4,{root:{x:.065,roll:-2,pitch:-2},tho:[-2,0,0],girR:[-10,-8],hipR:[6,2,0],knR:82,anR:[-16,0],handR:{p:[-.14,.82,-.12],f:[-.2,-1,0],n:[1,0,0],pole:[-.35,.2,-1]},effR:-.4},1],
   [2.4,{root:{x:.06,roll:-2,pitch:-3},tho:[-4,0,0],girR:[-18,-14],hipR:[-2,0,0],knR:144,anR:[-38,0],handR:{p:[-.10,.80,-.23],f:[-.2,-.8,.5],n:[1,0,0],pole:[-.3,.3,-1]},effR:-1},2],
   [5.2,{root:{x:.06,roll:-2,pitch:-3},tho:[-4,0,0],girR:[-18,-14],hipR:[-2,0,0],knR:144,anR:[-38,0],handR:{p:[-.10,.80,-.23],f:[-.2,-.8,.5],n:[1,0,0],pole:[-.3,.3,-1]},effR:-1},3],
   [6.3,{root:{x:.065,roll:-2,pitch:-2},tho:[-2,0,0],girR:[-10,-8],hipR:[6,2,0],knR:82,anR:[-16,0],handR:{p:[-.14,.82,-.12],f:[-.2,-1,0],n:[1,0,0],pole:[-.35,.2,-1]},effR:-.4},3],
   [7.2,{root:{x:.065,roll:-2},girR:[0,0],hipR:[13,3,0],knR:33,anR:[10,0],handR:{p:[-.20,.84,.0],f:[0,-1,0],n:[1,0,0],pole:[-.35,.1,-1]},effR:-.1},3],
   [7.8,{root:{pitch:0},tho:[0,0,0],girR:[0,0],hipR:[0,0,0],knR:4,anR:[0,0],handR:{p:[-.24,.84,.02],f:[0,-1,0],n:[1,0,0],pole:[-.35,.1,-1]},effR:-.05},3]
  ]},

 'ankle-single-heel-raise':{base:'stand',yaw:-75,pitch:8,side:true,
  props:[['table',{at:[0,0,.52],h:.95,w:.95,d:.45}]],
  pose:{hand:CNT_H,footL:null,hipL:[-4,-3,0],knL:74,anL:[-24,0]},
  keys:[
   [0,{root:{x:-.065,roll:2},footR:{x:.01,z:0},effR:.1},0],
   [1.6,{root:{x:-.065,roll:2,y:.058,z:.025},footR:{x:.01,z:0,heel:45},effR:1},1],
   [2.4,{root:{x:-.065,roll:2,y:.058,z:.025},footR:{x:.01,z:0,heel:45},effR:1},2],
   [4.4,{root:{x:-.065,roll:2},footR:{x:.01,z:0},effR:.1},3]
  ]},

 'ankle-heel-and-toe-walk':{base:'stand',yaw:-75,pitch:8,ground:'auto',on:'all',surf:0,
  props:[['wall',{at:[.50,0,0],ry:90,w:2.2}]],
  pose:{foot:null,sh:[0,12,0],el:18,shL:[0,28,20],elL:55},
  keys:[
   [0,{root:{z:-0.28},hipR:[16,0,0],knR:2,anR:[22,0],hipL:[-12,0,0],knL:6,anL:[18,0],toeR:12,halR:14,toeL:12,halL:14,eff:0.4},0],
   [0.65,{root:{z:-0.14},hipR:[1,0,0],knR:3,anR:[18,0],hipL:[10,0,0],knL:42,anL:[6,0],toeR:12,halR:14,toeL:12,halL:14,eff:0.8},0],
   [1.3,{root:{z:0},hipR:[-12,0,0],knR:6,anR:[18,0],hipL:[16,0,0],knL:2,anL:[22,0],toeR:12,halR:14,toeL:12,halL:14,eff:0.8},0],
   [1.95,{root:{z:0.14},hipR:[10,0,0],knR:42,anR:[6,0],hipL:[1,0,0],knL:3,anL:[18,0],toeR:12,halR:14,toeL:12,halL:14,eff:0.8},0],
   [2.6,{root:{z:0.28},hipR:[16,0,0],knR:2,anR:[22,0],hipL:[-12,0,0],knL:6,anL:[18,0],toeR:12,halR:14,toeL:12,halL:14,eff:0.8},0],
   [3.7,{root:{z:.28,yaw:90},hip:[0,2,0],knR:4,knL:32,an:[0,0],toe:4,hal:4,sh:[0,14,0],el:22,eff:.3},1],
   [4.8,{root:{z:0.28,yaw:180},hipR:[14,0,0],knR:6,anR:[-38,0],hipL:[-10,0,0],knL:8,anL:[-34,0],toeR:22,halR:22,toeL:22,halL:22,shR:[0,28,20],elR:55,shL:[0,12,0],elL:18,eff:1},1],
   [5.45,{root:{z:0.14,yaw:180},hipR:[1,0,0],knR:4,anR:[-36,0],hipL:[12,0,0],knL:40,anL:[-30,0],toeR:22,halR:22,toeL:22,halL:22,shR:[0,28,20],elR:55,shL:[0,12,0],elL:18,eff:1},1],
   [6.1,{root:{z:0,yaw:180},hipR:[-10,0,0],knR:8,anR:[-34,0],hipL:[14,0,0],knL:6,anL:[-38,0],toeR:22,halR:22,toeL:22,halL:22,shR:[0,28,20],elR:55,shL:[0,12,0],elL:18,eff:1},1],
   [6.75,{root:{z:-0.14,yaw:180},hipR:[12,0,0],knR:40,anR:[-30,0],hipL:[1,0,0],knL:4,anL:[-36,0],toeR:22,halR:22,toeL:22,halL:22,shR:[0,28,20],elR:55,shL:[0,12,0],elL:18,eff:1},2],
   [7.4,{root:{z:-0.28,yaw:180},hipR:[14,0,0],knR:6,anR:[-38,0],hipL:[-10,0,0],knL:8,anL:[-34,0],toeR:22,halR:22,toeL:22,halL:22,shR:[0,28,20],elR:55,shL:[0,12,0],elL:18,eff:1},2],
   [8.5,{root:{z:-.28,yaw:90},hip:[0,2,0],knR:32,knL:4,an:[0,0],toe:4,hal:4,sh:[0,14,0],el:22,eff:.2},3],
   [9.6,{root:{z:-0.28},hipR:[16,0,0],knR:2,anR:[22,0],hipL:[-12,0,0],knL:6,anL:[18,0],toeR:12,halR:14,toeL:12,halL:14,eff:0.4},0]
  ]},

 'knee-single-leg-sit-to-stand':{base:'stand',yaw:-75,pitch:8,side:true,
  props:[['chair',{at:[0,0,-.08]}]],
  pose:{footR:{x:.02,z:.30},footL:null,pro:60},
  keys:[
   [0,{root:{y:-.40,z:-.04,pitch:4},hipL:[100,3,0],knL:22,anL:[8,0],sh:[88,30,0],el:30,effR:.1},0],
   [.9,{root:{x:-.04,y:-.37,z:.07,pitch:36},hipL:[128,3,0],knL:28,anL:[10,0],tho:[-4,0,0],cer:[-18,0,0],sh:[90,112,0],el:8,effR:.9},1],
   [2.3,{root:{x:-.065,roll:2,y:-.02,z:.27,pitch:4},hipL:[32,3,0],knL:22,anL:[0,0],sh:[90,62,0],el:14,effR:1},1],
   [3.0,{root:{x:-.065,roll:2,y:-.02,z:.27,pitch:4},hipL:[32,3,0],knL:22,anL:[0,0],sh:[90,62,0],el:14,effR:.85},1],
   [4.4,{root:{x:-.04,y:-.37,z:.07,pitch:36},hipL:[128,3,0],knL:28,anL:[10,0],tho:[-4,0,0],cer:[-18,0,0],sh:[90,112,0],el:8,effR:.7},2],
   [5.4,{root:{y:-.40,z:-.04,pitch:4},hipL:[100,3,0],knL:22,anL:[8,0],sh:[88,30,0],el:30,effR:.1},3]
  ]},

 'ankle-plantarflexion-band':{base:'longsit',yaw:-78,pitch:12,side:true,
  props:[['band',{pts:['handR','footR','handL'],slack0:.95}]],
  pose:{hipL:[92,6,2],knL:2,anL:[-12,0],hipR:[93,4,2],knR:2,sh:[66,6,0],el:86,pro:20,fin:.82,th:[.6,.5,0]},
  keys:[
   [0,{anR:[22,0],toeR:4,halR:4,effR:.15},0],
   [.6,{anR:[22,0],toeR:4,halR:4,effR:.25},1],
   [2.0,{anR:[-44,0],toeR:-12,halR:-12,effR:1},2],
   [2.6,{anR:[-44,0],toeR:-12,halR:-12,effR:.9},2],
   [4.2,{anR:[22,0],toeR:4,halR:4,effR:.15},3]
  ]},

 'ankle-dorsiflexion-band':{base:'longsit',yaw:-78,pitch:12,side:true,
  props:[['anchorpost',{at:[-.12,0,1.35]}],['band',{pts:[[-.12,.08,1.35],'footR'],slack0:.55}]],
  pose:{hand:{p:[-.23,.03,.05],f:[-.15,-.45,.9],n:[0,-.9,-.45],pole:[-.4,.1,-1]},hipL:[92,6,2],knL:2,anL:[-12,0],hipR:[93,4,2],knR:2},
  keys:[
   [0,{anR:[-34,0],toeR:-6,halR:-6,effR:.1},0],
   [.6,{anR:[-34,0],toeR:-6,halR:-6,effR:.2},1],
   [2.0,{anR:[26,0],toeR:6,halR:6,effR:1},2],
   [2.6,{anR:[26,0],toeR:6,halR:6,effR:.9},2],
   [4.2,{anR:[-34,0],toeR:-6,halR:-6,effR:.1},3]
  ]},

 'knee-standing-hamstring-curl':{base:'stand',yaw:-85,pitch:8,side:true,
  props:[['table',{at:[0,0,.52],h:.95,w:.95,d:.45}],['band',{pts:[[-.08,.12,.52],'ankleR'],slack0:.58}]],
  pose:{hand:CNT_H,footL:{x:.02,z:0},footR:null},
  keys:[
   [0,{hipR:[0,0,0],knR:4,anR:[0,0],effR:.1},0],
   [.6,{root:{x:.065,roll:-2},hipR:[14,3,0],knR:36,anR:[10,0],effR:.25},0],
   [2.0,{root:{x:.065,roll:-2,pitch:3},hipR:[0,2,0],knR:108,anR:[-4,0],effR:1},1],
   [2.8,{root:{x:.065,roll:-2,pitch:3},hipR:[0,2,0],knR:108,anR:[-4,0],effR:.95},2],
   [4.8,{root:{x:.065,roll:-2},hipR:[13,3,0],knR:33,anR:[10,0],effR:.2},3],
   [5.5,{hipR:[0,0,0],knR:4,anR:[0,0],effR:.1},3]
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
   [0,{root:{y:.045},obj:{board:[0,0,0,0,0,0]},footR:{x:.05,y:.08,z:0,pitch:0,roll:0},footL:{x:.05,y:.08,z:0,pitch:0,roll:0},eff:.3},0],
   [1.2,{root:{y:.045,z:.025,pitch:2},obj:{board:[0,0,0,9,0,0]},footR:{x:.05,y:.08,z:0,pitch:9,roll:0},footL:{x:.05,y:.08,z:0,pitch:9,roll:0},eff:.8},1],
   [2.6,{root:{y:.04,x:-.025,roll:-1},obj:{board:[0,0,0,0,0,9]},footR:{x:.05,y:.062,z:0,pitch:0,roll:9},footL:{x:.05,y:.098,z:0,pitch:0,roll:-9},eff:.9},2],
   [4.0,{root:{y:.045,z:-.025,pitch:-1},obj:{board:[0,0,0,-9,0,0]},footR:{x:.05,y:.08,z:0,pitch:-9,roll:0},footL:{x:.05,y:.08,z:0,pitch:-9,roll:0},eff:.8},1],
   [5.4,{root:{y:.04,x:.025,roll:1},obj:{board:[0,0,0,0,0,-9]},footR:{x:.05,y:.098,z:0,pitch:0,roll:-9},footL:{x:.05,y:.062,z:0,pitch:0,roll:9},eff:.9},2],
   [6.8,{root:{y:.045},obj:{board:[0,0,0,0,0,0]},footR:{x:.05,y:.08,z:0,pitch:0,roll:0},footL:{x:.05,y:.08,z:0,pitch:0,roll:0},eff:.3},3]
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
  props:[['wall',{at:[0,0,-.63],side:'back'}],['ball',{name:'ball',r:.28,at:[0,.90,-.35]}]],
  pose:{foot:{x:.07,z:.24,yaw:6},sh:[16,12,0],el:14},
  keys:[
   [0,{root:{y:-.02,z:.02,pitch:2},obj:{ball:[0,.90,-.35,0,0,0]},eff:.15},0],
   [1.8,{root:{y:-.35,z:.02,pitch:8},obj:{ball:[0,.68,-.35,45,0,0]},sh:[28,16,0],el:22,eff:1},1],
   [2.6,{root:{y:-.35,z:.02,pitch:8},obj:{ball:[0,.68,-.35,45,0,0]},sh:[28,16,0],el:22,eff:1},2],
   [4.4,{root:{y:-.02,z:.02,pitch:2},obj:{ball:[0,.90,-.35,0,0,0]},eff:.15},3]
  ]}
};
