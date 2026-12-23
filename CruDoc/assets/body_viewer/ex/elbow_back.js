/* Elbow, wrist, hand and back exercises */
export default {
 'wrist-flexor-stretch':{base:'stand',side:true,yaw:-55,pitch:8,frame:'hum|ulna|rad|hand|f\\d|th|chest|head',
  pose:{shR:[104,86,0],elR:4,proR:-80},
  keys:[
   [0,{wrR:[0,0],finR:.06,thR:[.15,.1,.2],handL:{p:[-.01,1.28,.44],f:[-.9,.3,.1],n:[0,.4,.92],pole:[.5,-.8,-.2]},effR:0},0],
   [1.6,{wrR:[72,0],finR:0,thR:[.15,.1,.2],handL:{p:[-.04,1.27,.52],f:[-.95,.1,.1],n:[0,.15,.98],pole:[.5,-.8,-.2]},effR:-1},1],
   [4.6,{wrR:[72,0],finR:0,thR:[.15,.1,.2],handL:{p:[-.04,1.27,.52],f:[-.95,.1,.1],n:[0,.15,.98],pole:[.5,-.8,-.2]},effR:-1},2],
   [6.2,{wrR:[0,0],finR:.06,thR:[.15,.1,.2],handL:{p:[-.01,1.28,.44],f:[-.9,.3,.1],n:[0,.4,.92],pole:[.5,-.8,-.2]},effR:0},3]
  ]},

 'wrist-extensor-stretch':{base:'stand',side:true,yaw:-55,pitch:8,frame:'hum|ulna|rad|hand|f\\d|th|chest|head',
  pose:{shR:[104,86,0],elR:4,proR:80},
  keys:[
   [0,{wrR:[0,0],finR:.12,thR:[.15,.1,.2],handL:{p:[-.01,1.28,.44],f:[-.9,.3,.1],n:[0,-.4,.92],pole:[.5,-.8,-.2]},effR:0},0],
   [1.6,{wrR:[-72,0],finR:.3,thR:[.2,.15,.1],handL:{p:[-.04,1.31,.52],f:[-.95,-.2,.1],n:[0,-.25,.97],pole:[.5,-.8,-.2]},effR:-1},1],
   [4.6,{wrR:[-72,0],finR:.3,thR:[.2,.15,.1],handL:{p:[-.04,1.31,.52],f:[-.95,-.2,.1],n:[0,-.25,.97],pole:[.5,-.8,-.2]},effR:-1},2],
   [6.2,{wrR:[0,0],finR:.12,thR:[.15,.1,.2],handL:{p:[-.01,1.28,.44],f:[-.9,.3,.1],n:[0,-.4,.92],pole:[.5,-.8,-.2]},effR:0},3]
  ]},

 'elbow-eccentric-curl':{base:'sit',side:true,yaw:-55,pitch:14,frame:'hum|ulna|rad|hand|f\\d|th|chest',
  props:[['table',{at:[-.28,0,.14],w:.32,d:.34,h:.78}],['dumbbell',{hand:'R',kg:1}]],
  pose:{tho:[4,-4,-10],shR:[64,42,-8],elR:54,proR:80,finR:.8,thR:[.6,.5,0]},
  keys:[
   [0,{wrR:[-45,0],handL:{p:[-.16,.76,.33],f:[-.8,.2,.4],n:[0,-.9,.4],pole:[.5,-.6,-.4]},effR:.1},0],
   [1.4,{wrR:[55,0],handL:{p:[-.20,.84,.34],f:[-.9,-.2,.2],n:[0,-1,0],pole:[.5,-.5,-.4]},effR:.25},1],
   [4.4,{wrR:[-52,0],handL:{p:[-.14,.74,.31],f:[-.8,.2,.4],n:[0,-.9,.4],pole:[.5,-.6,-.4]},effR:.9},2],
   [4.8,{wrR:[-45,0],handL:{p:[-.16,.76,.33],f:[-.8,.2,.4],n:[0,-.9,.4],pole:[.5,-.6,-.4]},effR:.1},3]
  ]},

 'back-thoracic-extension':{base:'sit',yaw:-75,pitch:8,
  props:[['chair',{at:[0,0,.04]}]],noBase:true,
  pose:{foot:{x:.03,z:.38},root:{y:-.40,z:-.02},fin:.35,th:[.2,.15,0]},
  keys:[
   [0,{lum:[0,0,0],tho:[2,0,0],cer:[0,0,0],head:[0,0,0],chest:0,handR:{p:[-.06,1.16,-.14],f:[.9,.2,.3],n:[0,-.3,.95],pole:[-.9,.1,.2]},eff:.1},0],
   [1.8,{lum:[-8,0,0],tho:[-24,0,0],cer:[-14,0,0],head:[-10,0,0],chest:.3,handR:{p:[-.06,1.06,-.38],f:[.9,.2,.3],n:[0,.2,.98],pole:[-.9,.2,.1]},eff:.75},1],
   [3.2,{lum:[-8,0,0],tho:[-24,0,0],cer:[-14,0,0],head:[-10,0,0],chest:0,handR:{p:[-.06,1.06,-.38],f:[.9,.2,.3],n:[0,.2,.98],pole:[-.9,.2,.1]},eff:.65},2],
   [5.0,{lum:[0,0,0],tho:[2,0,0],cer:[0,0,0],head:[0,0,0],chest:0,handR:{p:[-.06,1.16,-.14],f:[.9,.2,.3],n:[0,-.3,.95],pole:[-.9,.1,.2]},eff:.1},3]
  ]},

 'back-open-book':{base:'sideL',side:true,yaw:22,pitch:28,
  pose:{shL:[142,72,0],elL:34,proL:0},
  keys:[
   [0,{tho:[0,0,0],lum:[0,0,0],cer:[0,14,0],head:[0,6,0],shR:[92,88,0],elR:8,proR:65,effR:.1},0],
   [2.0,{tho:[0,0,-38],lum:[0,0,-14],cer:[0,4,-36],head:[0,0,-14],shR:[-84,116,45],elR:8,proR:-30,effR:.85},1],
   [3.6,{tho:[0,0,-38],lum:[0,0,-14],cer:[0,4,-36],head:[0,0,-14],shR:[-84,116,45],elR:8,proR:-30,effR:.85},2],
   [5.6,{tho:[0,0,0],lum:[0,0,0],cer:[0,14,0],head:[0,6,0],shR:[92,88,0],elR:8,proR:65,effR:.1},3]
  ]},

 'back-wall-angel':{base:'stand',yaw:36,pitch:8,
  props:[['wall',{at:[0,0,-.15],side:'back',alpha:.38}]],
  pose:{root:{y:-.015,z:-.03},foot:{x:.04,z:.14},lum:[-4,0,0],tho:[-4,0,0]},
  keys:[
   [0,{sh:[-4,12,15],el:10,pro:20,gir:[0,-6],eff:.1},0],
   [1.4,{sh:[-6,86,85],el:88,pro:15,gir:[0,-14],eff:.6},1],
   [3.2,{sh:[-6,152,85],el:28,pro:15,gir:[12,-14],eff:1},2],
   [5.0,{sh:[-6,86,85],el:88,pro:15,gir:[0,-14],eff:.6},3],
   [6.4,{sh:[-4,12,15],el:10,pro:20,gir:[0,-6],eff:.1},0]
  ]},

 'elbow-triceps-extension':{base:'stand',side:true,yaw:-130,pitch:8,frame:'hum|ulna|rad|hand|head|C\\d|chest',
  props:[['dumbbell',{hand:'R',kg:1.5}]],
  pose:{shR:[80,166,-10],proR:0,finR:.8,thR:[.6,.5,0],handL:{p:[-.22,1.62,.02],f:[-.8,.2,.4],n:[-.2,1,0],pole:[.6,.2,-.4]}},
  keys:[
   [0,{elR:10,effR:.2},0],
   [1.0,{elR:10,effR:.25},1],
   [2.6,{elR:122,effR:.35},2],
   [4.2,{elR:10,effR:1},3],
   [4.8,{elR:10,effR:.2},0]
  ]},

 'wrist-pronation-supination':{base:'sit',side:true,yaw:-45,pitch:16,frame:'hum|ulna|rad|hand|f\\d|th|chest',
  props:[['table',{at:[-.38,0,.15],w:.44,d:.32,h:.765}]],
  pose:{shR:[42,42,-18],elR:54,wrR:[0,0],finR:.12,thR:[.1,.1,.3]},
  keys:[
   [0,{proR:0,effR:.1},0],
   [1.6,{proR:-80,effR:.85},1],
   [2.4,{proR:-80,effR:.85},2],
   [4.2,{proR:80,effR:.85},1],
   [5.0,{proR:80,effR:.85},3],
   [6.4,{proR:0,effR:.1},3]
  ]},

 'wrist-grip-squeeze':{base:'sit',side:true,yaw:-45,pitch:18,frame:'rad|hand|f\\d|th',
  props:[['softball',{hand:'R',col:'coral'}],['table',{at:[-.38,0,.15],w:.44,d:.32,h:.765}]],
  pose:{shR:[42,42,-18],elR:52,proR:-45,wrR:[10,0]},
  keys:[
   [0,{finR:.46,thR:[.35,.25,0],effR:.1},0],
   [1.4,{finR:.88,thR:[.75,.7,0],effR:1},1],
   [3.4,{finR:.88,thR:[.75,.7,0],effR:1},1],
   [4.8,{finR:.46,thR:[.35,.25,0],effR:.1},2],
   [5.4,{finR:.46,thR:[.35,.25,0],effR:.05},3]
  ]},

 'back-prone-t-raise':{base:'prone',yaw:-55,pitch:28,
  pose:{cer:[4,0,0],head:[8,0,0],el:6,pro:0},
  keys:[
   [0,{sh:[2,88,90],gir:[0,0],eff:.1},0],
   [1.6,{sh:[-20,88,90],gir:[-4,-18],eff:1},1],
   [2.8,{sh:[-20,88,90],gir:[-4,-18],eff:1},2],
   [4.8,{sh:[2,88,90],gir:[0,0],eff:.15},3]
  ]},

 'back-prone-y-raise':{base:'prone',yaw:-55,pitch:28,
  pose:{cer:[4,0,0],head:[8,0,0],el:6,pro:0},
  keys:[
   [0,{sh:[2,145,90],gir:[0,0],eff:.1},0],
   [1.2,{sh:[-10,145,90],gir:[-10,-16],eff:.6},1],
   [2.2,{sh:[-22,145,90],gir:[-12,-18],eff:1},2],
   [4.4,{sh:[2,145,90],gir:[0,0],eff:.15},3]
  ]},

 'back-doorway-chest-stretch':{base:'stand',yaw:36,pitch:10,
  props:[['doorway',{at:[0,0,.08],w:.80}]],
  pose:{fin:.15,th:[.15,.1,0]},
  keys:[
   [0,{root:{y:0,z:0,pitch:0},foot:{x:.04,z:0},tho:[0,0,0],hand:{p:[-.41,1.48,.02],f:[0,1,0],n:[0,0,1],pole:[-1,-.2,-.3]},eff:0},0],
   [1.8,{root:{y:-.025,z:.13,pitch:6},footR:{x:.04,z:.24},footL:{x:.04,z:-.04},tho:[-8,0,0],hand:{p:[-.41,1.48,.02],f:[0,1,0],n:[0,0,1],pole:[-1,-.2,-.4]},eff:-1},1],
   [4.8,{root:{y:-.025,z:.13,pitch:6},footR:{x:.04,z:.24},footL:{x:.04,z:-.04},tho:[-8,0,0],hand:{p:[-.41,1.48,.02],f:[0,1,0],n:[0,0,1],pole:[-1,-.2,-.4]},eff:-1},2],
   [6.4,{root:{y:0,z:0,pitch:0},foot:{x:.04,z:0},tho:[0,0,0],hand:{p:[-.41,1.48,.02],f:[0,1,0],n:[0,0,1],pole:[-1,-.2,-.3]},eff:0},3]
  ]},

 'back-seated-rotation':{base:'sit',alt:true,yaw:-28,pitch:10,
  pose:{shR:[116,56,-55],elR:112,proR:25,shL:[110,60,-55],elL:108,proL:25,fin:.3},
  keys:[
   [0,{lum:[0,0,0],tho:[0,0,0],cer:[0,0,0],eff:.1},0],
   [1.8,{lum:[0,0,-10],tho:[0,0,-32],cer:[0,0,-10],eff:.9},1],
   [3.0,{lum:[0,0,-10],tho:[0,0,-32],cer:[0,0,-10],eff:.9},2],
   [4.8,{lum:[0,0,0],tho:[0,0,0],cer:[0,0,0],eff:.1},3]
  ]},

 'wrist-extension-band':{base:'sit',side:true,yaw:-55,pitch:14,frame:'hum|ulna|rad|hand|f\\d|th|chest',
  props:[['table',{at:[-.38,0,.15],w:.44,d:.32,h:.765}],['band',{pts:['handR','footR'],slack0:.55,col:'coral'}]],
  pose:{shR:[42,42,-18],elR:54,proR:80,finR:.8,thR:[.6,.5,0]},
  keys:[
   [0,{wrR:[-45,0],effR:.1},0],
   [1.0,{wrR:[-45,0],effR:.2},1],
   [2.4,{wrR:[58,0],effR:1},2],
   [4.8,{wrR:[-48,0],effR:.3},3]
  ]},

 'wrist-flexion-band':{base:'sit',side:true,yaw:-55,pitch:14,frame:'hum|ulna|rad|hand|f\\d|th|chest',
  props:[['table',{at:[-.38,0,.15],w:.44,d:.32,h:.765}],['band',{pts:['handR','footR'],slack0:.55,col:'coral'}]],
  pose:{shR:[42,42,-18],elR:54,proR:-80,finR:.8,thR:[.6,.5,0]},
  keys:[
   [0,{wrR:[40,0],effR:.1},0],
   [1.0,{wrR:[40,0],effR:.2},1],
   [2.4,{wrR:[-62,0],effR:1},2],
   [4.6,{wrR:[40,0],effR:.3},3]
  ]},

 'wrist-deviation':{base:'sit',side:true,yaw:-65,pitch:14,frame:'ulna|rad|hand|f\\d|th',
  props:[['table',{at:[-.38,0,.15],w:.44,d:.32,h:.765}]],
  pose:{shR:[42,42,-18],elR:54,proR:0,finR:.12,thR:[.1,.1,.3]},
  keys:[
   [0,{wrR:[0,0],effR:.1},0],
   [1.5,{wrR:[0,24],effR:.85},1],
   [2.8,{wrR:[0,0],effR:.35},2],
   [4.2,{wrR:[0,-32],effR:.85},1],
   [5.6,{wrR:[0,0],effR:.1},3]
  ]},

 'back-roller-extension':{base:'crook',yaw:95,pitch:14,on:'seat',surf:0,
  props:[['mat',{at:[0,0,-.02]}],['roller',{at:[0,0,-.34],r:.065,len:.75}]],noBase:true,
  pose:{hip:[74,3,2],kn:110,an:[-24,0],foot:null,fin:.35,th:[.2,.15,0]},
  keys:[
   [0,{root:{pitch:-80},lum:[4,0,0],tho:[10,0,0],cer:[10,0,0],head:[6,0,0],handR:{p:[-.06,.35,-.68],f:[.9,0,-.3],n:[0,.3,-.95],pole:[-.8,.6,-.2]},eff:.15},0],
   [1.2,{root:{pitch:-80},lum:[4,0,0],tho:[10,0,0],cer:[10,0,0],head:[6,0,0],handR:{p:[-.06,.35,-.68],f:[.9,0,-.3],n:[0,.3,-.95],pole:[-.8,.6,-.2]},eff:.2},1],
   [3.0,{root:{pitch:-80},lum:[-2,0,0],tho:[-14,0,0],cer:[6,0,0],head:[4,0,0],handR:{p:[-.06,.27,-.71],f:[.9,0,-.3],n:[0,.4,-.92],pole:[-.8,.6,-.2]},eff:.85},2],
   [5.0,{root:{pitch:-80},lum:[4,0,0],tho:[10,0,0],cer:[10,0,0],head:[6,0,0],handR:{p:[-.06,.35,-.68],f:[.9,0,-.3],n:[0,.3,-.95],pole:[-.8,.6,-.2]},eff:.2},3]
  ]},

 'back-band-pull-apart':{base:'stand',yaw:32,pitch:8,
  props:[['band',{pts:['handR','handL'],slack0:.36,col:'teal'}]],
  pose:{el:8,pro:65,fin:.85,th:[.6,.5,0]},
  keys:[
   [0,{sh:[84,86,0],gir:[0,6],eff:.1},0],
   [1.8,{sh:[4,86,0],gir:[-2,-18],eff:1},1],
   [2.8,{sh:[4,86,0],gir:[-2,-18],eff:1},2],
   [4.8,{sh:[84,86,0],gir:[0,6],eff:.2},3]
  ]},

 'elbow-extension-stretch':{base:'sit',side:true,yaw:-68,pitch:12,frame:'hum|ulna|rad|hand|chest',
  props:[['table',{at:[-.34,0,.02],w:.42,d:.36,h:.785}],['towelroll',{at:[-.32,.83,.14],r:.045,len:.28}],['dumbbell',{hand:'R',kg:1}]],
  pose:{shR:[46,52,-16],proR:-75,finR:.75,thR:[.6,.5,0]},
  keys:[
   [0,{elR:36,effR:0},0],
   [1.4,{elR:24,effR:-.4},1],
   [3.2,{elR:8,effR:-1},2],
   [6.0,{elR:8,effR:-1},3]
  ]},

 'wrist-finger-extension-band':{base:'sit',side:true,yaw:-45,pitch:28,frame:'rad|hand|f\\d|th',
  props:[['table',{at:[-.38,0,.27],w:.46,d:.54,h:.817}]],
  pose:{shR:[42,42,10],elR:57.5,proR:66.6,wrR:[13,2]},
  keys:[
   [0,{finR:.06,sprR:0,thR:[-.1,.05,.4],effR:.1},0],
   [1.0,{finR:.06,sprR:0,thR:[-.1,.05,.4],effR:.15},1],
   [2.6,{finR:0,sprR:26,thR:[-.19,0,.9],effR:1},2],
   [4.6,{finR:.06,sprR:0,thR:[-.1,.05,.4],effR:.15},3]
  ]},

 'wrist-tendon-glides':{base:'sit',side:true,yaw:-85,pitch:10,frame:'rad|hand|f\\d|th',
  props:[['table',{at:[-.36,0,.18],w:.44,d:.42,h:.78}]],
  pose:{shR:[46,40,-16],elR:112,proR:-25,wrR:[0,0]},
  keys:[
   [0,{finR:[[0,0,0],[0,0,0],[0,0,0],[0,0,0]],thR:[.1,.05,.25],effR:.1},0],
   [1.2,{finR:[[85,0,0],[85,0,0],[85,0,0],[85,0,0]],thR:[.35,.1,.2],effR:.75},1],
   [2.6,{finR:[[85,0,0],[85,0,0],[85,0,0],[85,0,0]],thR:[.35,.1,.2],effR:.75},1],
   [3.8,{finR:[[0,98,70],[0,98,70],[0,98,70],[0,98,70]],thR:[.35,.4,.1],effR:.85},2],
   [5.2,{finR:[[0,98,70],[0,98,70],[0,98,70],[0,98,70]],thR:[.35,.4,.1],effR:.85},2],
   [6.4,{finR:[[85,102,65],[85,102,65],[85,102,65],[85,102,65]],thR:[.75,.7,0],effR:1},3],
   [7.8,{finR:[[85,102,65],[85,102,65],[85,102,65],[85,102,65]],thR:[.75,.7,0],effR:1},3],
   [9.2,{finR:[[0,0,0],[0,0,0],[0,0,0],[0,0,0]],thR:[.1,.05,.25],effR:.1},0]
  ]},

 'wrist-thumb-opposition':{base:'sit',side:true,yaw:-45,pitch:28,frame:'rad|hand|f\\d|th',
  props:[['table',{at:[-.38,0,.15],w:.44,d:.32,h:.765}]],
  pose:{shR:[42,42,-18],elR:52,proR:-80,wrR:[5,0]},
  keys:[
   [0,{finR:[[0,0,0],[0,0,0],[0,0,0],[0,0,0]],thR:[.05,.05,.55],effR:.1},0],
   [1.1,{finR:[[45,62,45],[4,4,4],[4,4,4],[4,4,4]],thR:[.35,.65,0],effR:.8},1],
   [2.0,{finR:[[0,0,0],[0,0,0],[0,0,0],[0,0,0]],thR:[.05,.05,.55],effR:.2},2],
   [3.0,{finR:[[4,4,4],[50,64,45],[4,4,4],[4,4,4]],thR:[.58,.65,0],effR:.85},2],
   [3.9,{finR:[[0,0,0],[0,0,0],[0,0,0],[0,0,0]],thR:[.05,.05,.55],effR:.2},3],
   [4.9,{finR:[[4,4,4],[4,4,4],[55,66,45],[4,4,4]],thR:[.78,.68,0],effR:.9},3],
   [5.8,{finR:[[0,0,0],[0,0,0],[0,0,0],[0,0,0]],thR:[.05,.05,.55],effR:.2},3],
   [6.8,{finR:[[4,4,4],[4,4,4],[4,4,4],[58,68,45]],thR:[.98,.72,0],effR:.95},3],
   [7.8,{finR:[[0,0,0],[0,0,0],[0,0,0],[0,0,0]],thR:[.05,.05,.55],effR:.1},0]
  ]},

 'back-prone-w-raise':{base:'prone',yaw:-55,pitch:28,
  pose:{cer:[4,0,0],head:[8,0,0],el:95,pro:65},
  keys:[
   [0,{sh:[-4,46,90],gir:[0,0],eff:.1},0],
   [1.2,{sh:[-12,46,90],gir:[-10,-16],eff:.6},1],
   [2.2,{sh:[-20,46,92],gir:[-12,-18],eff:1},2],
   [4.2,{sh:[-4,46,90],gir:[0,0],eff:.15},3]
  ]},

 'back-thread-the-needle':{base:'quad',alt:true,yaw:55,pitch:16,
  keys:[
   [0,{root:{y:-.425,z:-.28,pitch:86},tho:[0,0,0],lum:[0,0,0],cer:[-14,0,0],head:[-8,0,0],handR:{p:[-.17,0,.27],f:[-.1,0,1],n:[0,-1,0],pole:[-.6,0,-1]},handL:{p:[.17,0,.27],f:[.1,0,1],n:[0,-1,0],pole:[.6,0,-1]},effR:.1},0],
   [1.0,{root:{y:-.43,z:-.28,pitch:88},tho:[8,0,18],lum:[4,0,6],cer:[-6,8,12],head:[0,5,5],handR:{p:[.02,.13,.20],f:[.85,-.2,.4],n:[-.3,-.6,-.7],pole:[-.8,-.1,.5]},handL:{p:[.17,0,.27],f:[.1,0,1],n:[0,-1,0],pole:[.7,.15,-.7]},effR:.5},1],
   [2.2,{root:{y:-.44,z:-.28,pitch:90},tho:[16,0,36],lum:[8,0,12],cer:[0,16,24],head:[0,10,10],handR:{p:[.235,.035,.165],f:[1,0,.05],n:[0,.6,-.8],pole:[-.6,-.6,.5]},handL:{p:[.17,0,.27],f:[.1,0,1],n:[0,-1,0],pole:[.8,.3,-.5]},effR:.85},1],
   [4.4,{root:{y:-.44,z:-.28,pitch:90},tho:[16,0,36],lum:[8,0,12],cer:[0,16,24],head:[0,10,10],handR:{p:[.235,.035,.165],f:[1,0,.05],n:[0,.6,-.8],pole:[-.6,-.6,.5]},handL:{p:[.17,0,.27],f:[.1,0,1],n:[0,-1,0],pole:[.8,.3,-.5]},effR:.85},2],
   [5.4,{root:{y:-.43,z:-.28,pitch:88},tho:[8,0,18],lum:[4,0,6],cer:[-6,8,12],head:[0,5,5],handR:{p:[.02,.13,.20],f:[.85,-.2,.4],n:[-.3,-.6,-.7],pole:[-.8,-.1,.5]},handL:{p:[.17,0,.27],f:[.1,0,1],n:[0,-1,0],pole:[.7,.15,-.7]},effR:.4},3],
   [6.4,{root:{y:-.425,z:-.28,pitch:86},tho:[0,0,0],lum:[0,0,0],cer:[-14,0,0],head:[-8,0,0],handR:{p:[-.17,0,.27],f:[-.1,0,1],n:[0,-1,0],pole:[-.6,0,-1]},handL:{p:[.17,0,.27],f:[.1,0,1],n:[0,-1,0],pole:[.6,0,-1]},effR:.1},3]
  ]},

 'back-lat-stretch':{base:'stand',alt:true,yaw:-115,pitch:10,
  props:[['doorway',{at:[0,0,.46],w:.76}]],
  pose:{finR:.8,thR:[.6,.5,0],handR:{p:[-.35,1.48,.42],f:[0,1,0],n:[1,0,0],pole:[-.5,-1,0]}},
  keys:[
   [0,{root:{x:0,y:0,z:0,pitch:0,roll:0},foot:{x:.04,z:0},lum:[0,0,0],tho:[0,0,0],shL:[0,10,0],elL:12,effR:0},0],
   [1.8,{root:{x:.07,y:-.12,z:-.30,pitch:34,roll:-8},foot:{x:.06,z:-.32},lum:[12,12,0],tho:[14,18,0],shL:[20,16,0],elL:20,effR:-1},1],
   [4.8,{root:{x:.07,y:-.12,z:-.30,pitch:34,roll:-8},foot:{x:.06,z:-.32},lum:[12,12,0],tho:[14,18,0],shL:[20,16,0],elL:20,effR:-1},2],
   [6.4,{root:{x:0,y:0,z:0,pitch:0,roll:0},foot:{x:.04,z:0},lum:[0,0,0],tho:[0,0,0],shL:[0,10,0],elL:12,effR:0},3]
  ]},

 'wrist-ulnar-nerve-glide':{base:'stand',side:true,yaw:14,pitch:6,
  pose:{wrR:[0,0],finR:.06,thR:[.1,.1,.2]},
  keys:[
   [0,{shR:[0,88,0],elR:5,proR:-75,wrR:[0,0],effR:.1},0],
   [1.8,{shR:[6,88,60],elR:136,proR:55,wrR:[65,0],effR:.25},1],
   [3.6,{shR:[0,88,0],elR:5,proR:-75,wrR:[0,0],effR:.15},2],
   [5.4,{shR:[6,88,60],elR:136,proR:55,wrR:[65,0],effR:.25},3],
   [7.2,{shR:[0,88,0],elR:5,proR:-75,wrR:[0,0],effR:.1},3]
  ]},

 'hand-gripper-squeeze':{base:'sit',side:true,yaw:-45,pitch:18,frame:'rad|hand|f\\d|th',
  info:{name:'Hand gripper squeeze',region:'elbowWrist',goal:'Builds grip and finger strength using a hand gripper.',steps:['Rest your forearm on a table holding the hand gripper.','Squeeze the handles together firmly and hold.','Slowly open your hand to release.','Repeat.'],cautions:'Stop if you feel sharp pain in the wrist or fingers.',sets:2,reps:10,holdSeconds:3,perDay:1,muscles:['m_flexor_digitorum_profundus','m_humero_ulnar_head_of_flexor_digitorum_superficialis'],equipment:['Hand gripper','Table']},
  props:[['gripper',{hand:'R'}],['table',{at:[-.38,0,.15],w:.44,d:.32,h:.765}]],
  pose:{shR:[42,42,-18],elR:52,proR:-35,wrR:[8,0]},
  keys:[
   [0,{finR:.45,thR:[.35,.3,0],effR:.1},0],
   [1.4,{finR:.88,thR:[.7,.65,0],effR:1},1],
   [3.0,{finR:.88,thR:[.7,.65,0],effR:1},1],
   [4.4,{finR:.45,thR:[.35,.3,0],effR:.1},2],
   [5.0,{finR:.45,thR:[.35,.3,0],effR:.05},3]
  ]},

 'hand-putty-pinch':{base:'sit',side:true,yaw:-45,pitch:22,frame:'rad|hand|f\\d|th',
  info:{name:'Putty pinch',region:'elbowWrist',goal:'Strengthens thumb and finger pinch grip with therapy putty.',steps:['Hold a ball of therapy putty between your thumb and fingers.','Pinch your thumb and index finger firmly into the putty.','Hold briefly, then relax your pinch.','Repeat with your other fingers.'],cautions:'Use softer putty if your finger joints ache.',sets:2,reps:10,holdSeconds:3,perDay:1,muscles:['m_flexor_pollicis_longus','m_flexor_digitorum_profundus'],equipment:['Putty','Table']},
  props:[['putty',{hand:'R',col:'yellow'}],['table',{at:[-.38,0,.15],w:.44,d:.32,h:.765}]],
  pose:{shR:[42,42,-18],elR:52,proR:-40,wrR:[8,0]},
  keys:[
   [0,{finR:[[.4,.4,.4],[.4,.4,.4],.18,.18],thR:[.35,.3,0],effR:.1},0],
   [1.4,{finR:[[.85,.8,.75],[.85,.8,.75],.25,.25],thR:[.65,.75,0],effR:1},1],
   [2.8,{finR:[[.85,.8,.75],[.85,.8,.75],.25,.25],thR:[.65,.75,0],effR:1},2],
   [4.2,{finR:[[.4,.4,.4],[.4,.4,.4],.18,.18],thR:[.35,.3,0],effR:.1},3]
  ]},

 'wrist-dumbbell-curl':{base:'sit',side:true,yaw:-55,pitch:14,frame:'hum|ulna|rad|hand|f\\d|th',
  info:{name:'Wrist curl with dumbbell',region:'elbowWrist',goal:'Strengthens the inner forearm muscles that flex the wrist.',steps:['Rest your forearm on a table, palm up, hand past the edge.','Hold a light dumbbell with your wrist relaxed down.','Curl the weight upward by bending only your wrist.','Lower slowly back to the start.'],cautions:'Keep your forearm flat on the table throughout.',sets:2,reps:12,holdSeconds:0,perDay:1,muscles:['m_flexor_carpi_radialis','m_humeral_head_of_flexor_carpi_ulnaris'],equipment:['Light dumbbells','Table']},
  props:[['dumbbell',{hand:'R',kg:1}],['table',{at:[-.38,0,.15],w:.44,d:.32,h:.765}]],
  pose:{shR:[42,42,-18],elR:54,proR:-80,finR:.8,thR:[.6,.5,0]},
  keys:[
   [0,{wrR:[42,0],effR:.1},0],
   [1.0,{wrR:[42,0],effR:.2},1],
   [2.5,{wrR:[-62,0],effR:1},2],
   [4.8,{wrR:[42,0],effR:.25},3]
  ]},

 'wrist-dumbbell-extension':{base:'sit',side:true,yaw:-55,pitch:14,frame:'hum|ulna|rad|hand|f\\d|th',
  info:{name:'Wrist extension with dumbbell',region:'elbowWrist',goal:'Strengthens the outer forearm muscles that lift the wrist.',steps:['Rest your forearm on a table, palm down, hand past the edge.','Hold a light dumbbell with your wrist relaxed down.','Lift the back of your hand upward.','Lower slowly back to the start.'],cautions:'Use a light weight and move smoothly.',sets:2,reps:12,holdSeconds:0,perDay:1,muscles:['m_extensor_carpi_radialis_longus','m_extensor_carpi_radialis_brevis'],equipment:['Light dumbbells','Table']},
  props:[['dumbbell',{hand:'R',kg:1}],['table',{at:[-.38,0,.15],w:.44,d:.32,h:.765}]],
  pose:{shR:[42,42,-18],elR:54,proR:80,finR:.8,thR:[.6,.5,0]},
  keys:[
   [0,{wrR:[-45,0],effR:.1},0],
   [1.0,{wrR:[-45,0],effR:.2},1],
   [2.5,{wrR:[58,0],effR:1},2],
   [4.8,{wrR:[-45,0],effR:.25},3]
  ]},

 'hand-finger-lifts':{base:'sit',side:true,yaw:-95,pitch:12,frame:'rad|hand|f\\d|th',
  info:{name:'Individual finger lifts',region:'elbowWrist',goal:'Improves finger independence and extensor control.',steps:['Place your forearm and palm flat on a table.','Lift your index finger up off the table while keeping the others down, then lower it.','Lift your middle finger up and lower it.','Continue with your ring finger and little finger in turn.'],cautions:'Keep your palm resting gently on the table.',sets:2,reps:8,holdSeconds:0,perDay:1,muscles:['m_extensor_digitorum'],equipment:['Table']},
  props:[['table',{at:[-.38,0,.27],w:.46,d:.54,h:.817}]],
  pose:{shR:[42,42,10],elR:57.5,proR:66.6,wrR:[13,2],thR:[-.19,.05,.55]},
  keys:[
   [0,{finR:[[8,5,4],[8,5,4],[8,5,4],[8,5,4]],effR:.1},0],
   [0.9,{finR:[[-48,-12,-8],[8,5,4],[8,5,4],[8,5,4]],effR:.8},1],
   [1.8,{finR:[[8,5,4],[8,5,4],[8,5,4],[8,5,4]],effR:.2},1],
   [2.7,{finR:[[8,5,4],[-48,-12,-8],[8,5,4],[8,5,4]],effR:.85},2],
   [3.6,{finR:[[8,5,4],[8,5,4],[8,5,4],[8,5,4]],effR:.2},2],
   [4.5,{finR:[[8,5,4],[8,5,4],[-48,-12,-8],[8,5,4]],effR:.85},3],
   [5.4,{finR:[[8,5,4],[8,5,4],[8,5,4],[8,5,4]],effR:.2},3],
   [6.3,{finR:[[8,5,4],[8,5,4],[8,5,4],[-48,-12,-8]],effR:.9},3],
   [7.2,{finR:[[8,5,4],[8,5,4],[8,5,4],[8,5,4]],effR:.1},0]
  ]}
};
