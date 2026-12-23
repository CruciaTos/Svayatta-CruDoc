/* Core, balance, breathing and gait exercises */
export default {
 'core-dead-bug':{base:'supine',alt:true,yaw:70,pitch:14,
  pose:{sh:[90,90,0],el:6,pro:0,hip:[90,4,0],kn:90,an:[5,0]},
  keys:[
   [0,{eff:.15},0],
   [.9,{lum:[6,0,0],eff:.35},1],
   [2.6,{lum:[6,0,0],shR:[90,162,0],elR:8,hipL:[18,4,0],knL:8,anL:[0,0],eff:1},2],
   [3.4,{lum:[6,0,0],shR:[90,162,0],elR:8,hipL:[18,4,0],knL:8,anL:[0,0],eff:1},2],
   [5,{eff:.15},3]
  ]},

 'core-plank':{base:'elbowplank',yaw:75,pitch:8,
  keys:[
   [0,{root:{y:-.66,z:-.10,pitch:90},foot:{z:-.94,heel:62,pole:[0,-1,0]},hand:{p:[-.17,.04,.72],f:[0,0,1],n:[0,-1,0],pole:[-.1,-.8,-.6]},lum:[-16,0,0],cer:[-12,0,0],eff:.1},0],
   [1.6,{foot:{z:-.99,heel:72,pole:[0,-1,0]},eff:1},1],
   [3.8,{foot:{z:-.99,heel:72,pole:[0,-1,0]},eff:1},2],
   [5.4,{root:{y:-.66,z:-.10,pitch:90},foot:{z:-.94,heel:62,pole:[0,-1,0]},hand:{p:[-.17,.04,.72],f:[0,0,1],n:[0,-1,0],pole:[-.1,-.8,-.6]},lum:[-16,0,0],cer:[-12,0,0],eff:.1},3]
  ]},

 'core-side-plank-knees':{base:'sideR',side:true,on:'all',yaw:22,pitch:12,
  keys:[
   [0,{root:{roll:74},hip:[32,-8,0],kn:90,shR:[18,72,0],elR:96,shL:[0,14,0],elL:18,cer:[0,-12,0],eff:.15},0],
   [1.6,{root:{roll:76},hip:[5,0,0],kn:92,shR:[0,82,0],elR:90,shL:[0,12,0],elL:14,lum:[0,4,0],cer:[0,-8,0],eff:1},1],
   [3.6,{root:{roll:76},hip:[5,0,0],kn:92,shR:[0,82,0],elR:90,shL:[0,12,0],elL:14,lum:[0,4,0],cer:[0,-8,0],eff:1},2],
   [5.2,{root:{roll:74},hip:[32,-8,0],kn:90,shR:[18,72,0],elR:96,shL:[0,14,0],elL:18,cer:[0,-12,0],eff:.15},3]
  ]},

 'bal-single-leg-stance':{base:'stand',side:true,yaw:28,pitch:6,
  props:[['table',{at:[-.48,0,.05],w:.42,d:1.1,h:.88}]],
  pose:{handR:{p:[-.28,.90,.12],f:[0,0,1],n:[0,-1,0],pole:[-.6,-.6,-.3]},shL:[0,10,0],elL:14},
  keys:[
   [0,{footR:{x:.03},footL:{x:.03},eff:.15},0],
   [1.2,{footR:{x:.03,y:.11,z:-.08,heel:-14},footL:{x:.03},eff:.8},1],
   [3.4,{footR:{x:.03,y:.11,z:-.08,heel:-14},footL:{x:.03},eff:1},2],
   [4.6,{footR:{x:.03},footL:{x:.03},eff:.15},3]
  ]},

 'bal-tandem-stance':{base:'stand',alt:true,yaw:52,pitch:6,
  props:[['table',{at:[0,0,.48],w:1.1,d:.42,h:.88}]],
  pose:{hand:{p:[-.16,.91,.28],f:[0,0,1],n:[0,-1,0],pole:[-.4,-.7,-.4]}},
  keys:[
   [0,{root:{y:-.015},foot:{x:.03}},0],
   [1.2,{root:{y:-.03},footR:{x:-.08,z:.12},footL:{x:-.08,z:-.12}},1],
   [3.4,{root:{y:-.03},footR:{x:-.08,z:.12},footL:{x:-.08,z:-.12}},2],
   [4.6,{root:{y:-.015},foot:{x:.03}},3]
  ]},

 'bal-sit-to-stand':{base:'stand',yaw:55,pitch:6,
  props:[['chair',{at:[0,0,-.12]}]],
  keys:[
   [0,{root:{y:-.38,z:.02,pitch:4},foot:{x:.03,z:.30},sh:[65,24,0],el:55,pro:60,eff:.1},0],
   [1.2,{root:{y:-.24,z:.14,pitch:26},tho:[-6,0,0],cer:[-10,0,0],foot:{x:.03,z:.30},sh:[85,48,0],el:32,pro:30,eff:1},1],
   [2.4,{root:{y:0,z:.28,pitch:0},foot:{x:.03,z:.30},sh:[0,8,0],el:12,pro:10,eff:.25},2],
   [3.2,{root:{y:0,z:.28,pitch:0},foot:{x:.03,z:.30},sh:[0,8,0],el:12,pro:10,eff:.2},2],
   [4.4,{root:{y:-.22,z:.16,pitch:22},tho:[-4,0,0],cer:[-8,0,0],foot:{x:.03,z:.30},sh:[85,44,0],el:35,pro:35,eff:.75},3],
   [5.6,{root:{y:-.38,z:.02,pitch:4},foot:{x:.03,z:.30},sh:[65,24,0],el:55,pro:60,eff:.1},3]
  ]},

 'breath-diaphragmatic':{base:'crook',yaw:62,pitch:22,
  pose:{foot:{x:.02,z:.42},handL:{p:[0,.22,-.22],f:[-1,0,-.1],n:[0,-1,0],pole:[.7,-.2,-.2]}},
  keys:[
   [0,{belly:0,handR:{p:[0,.21,-.03],f:[1,0,.1],n:[0,-1,0],pole:[-.7,-.2,.2]},eff:.1},0],
   [2.2,{belly:1,handR:{p:[0,.235,-.03],f:[1,0,.1],n:[0,-1,0],pole:[-.7,-.2,.2]},eff:1},1],
   [2.8,{belly:1,handR:{p:[0,.235,-.03],f:[1,0,.1],n:[0,-1,0],pole:[-.7,-.2,.2]},eff:.9},2],
   [5.6,{belly:0,handR:{p:[0,.21,-.03],f:[1,0,.1],n:[0,-1,0],pole:[-.7,-.2,.2]},eff:.1},3]
  ]},

 'breath-pursed-lip':{base:'sit',yaw:30,pitch:6,frame:'head|C\\d|T\\d|chest|hum',
  pose:{gir:[-5,0],sh:[45,20,0],el:68,pro:75},
  keys:[
   [0,{chest:0,ribs:0,belly:0,jaw:0},0],
   [2.0,{chest:.9,ribs:.85,belly:.9,jaw:0},1],
   [2.5,{chest:.9,ribs:.85,belly:.9,jaw:8},2],
   [6.5,{chest:0,ribs:0,belly:0,jaw:6},3],
   [7.0,{chest:0,ribs:0,belly:0,jaw:0},0]
  ]},

 'breath-rib-expansion':{base:'sit',yaw:22,pitch:6,frame:'head|C\\d|T\\d|chest|hum|ulna|hand',
  keys:[
   [0,{ribs:0,chest:0,belly:0,hand:{p:[-.15,.74,.01],f:[0,0,1],n:[1,0,0],pole:[-1,-.3,-.4]},eff:.1},0],
   [2.2,{ribs:1,chest:.4,belly:.3,hand:{p:[-.162,.744,.01],f:[0,0,1],n:[1,0,0],pole:[-1,-.3,-.4]},eff:1},1],
   [4.8,{ribs:0,chest:0,belly:0,hand:{p:[-.15,.74,.01],f:[0,0,1],n:[1,0,0],pole:[-1,-.3,-.4]},eff:.1},2],
   [5.4,{ribs:0,chest:0,belly:0,hand:{p:[-.15,.74,.01],f:[0,0,1],n:[1,0,0],pole:[-1,-.3,-.4]},eff:.1},3]
  ]},

 'bal-weight-shift':{base:'stand',alt:true,yaw:22,pitch:10,
  props:[['table',{at:[0,0,.48],w:1.1,d:.42,h:.88}]],
  pose:{root:{y:-.015},foot:{x:.09,yaw:5},hand:{p:[-.17,.91,.28],f:[0,0,1],n:[0,-1,0],pole:[-.4,-.7,-.4]}},
  keys:[
   [0,{root:{x:0,y:-.015}},0],
   [1.4,{root:{x:-.10,y:-.025}},1],
   [2.4,{root:{x:-.10,y:-.025}},2],
   [3.8,{root:{x:0,y:-.015}},3]
  ]},

 'bal-head-turns':{base:'stand',alt:true,yaw:18,pitch:4,
  props:[['table',{at:[0,0,.48],w:1.1,d:.42,h:.88}]],
  pose:{foot:{x:.07,yaw:5},hand:{p:[-.16,.91,.28],f:[0,0,1],n:[0,-1,0],pole:[-.4,-.7,-.4]}},
  keys:[
   [0,{cer:[0,0,0],head:[0,0,0]},0],
   [1.4,{cer:[0,0,38],head:[0,0,16]},1],
   [2.0,{cer:[0,0,38],head:[0,0,16]},2],
   [3.4,{cer:[0,0,0],head:[0,0,0]},3]
  ]},

 'breath-thoracic-expansion':{base:'sit',yaw:24,pitch:6,
  keys:[
   [0,{sh:[55,22,0],el:75,pro:70,chest:0,ribs:0,eff:.1},0],
   [2.2,{sh:[15,145,35],el:12,pro:10,chest:1,ribs:1,tho:[-8,0,0],eff:1},1],
   [4.6,{sh:[55,22,0],el:75,pro:70,chest:0,ribs:0,eff:.15},2],
   [5.2,{sh:[55,22,0],el:75,pro:70,chest:0,ribs:0,eff:.1},3]
  ]},

 'core-heel-taps':{base:'supine',alt:true,yaw:75,pitch:12,
  pose:{sh:[0,16,0],el:12,pro:60,hip:[90,4,0],kn:90,an:[12,0]},
  keys:[
   [0,{eff:.15},0],
   [.8,{lum:[6,0,0],eff:.4},1],
   [2.3,{lum:[6,0,0],hipR:[42,4,0],knR:88,anR:[18,0],eff:1},2],
   [3.8,{lum:[6,0,0],eff:.25},3],
   [4.4,{eff:.15},3]
  ]},

 'core-pallof-press':{base:'stand',side:true,yaw:32,pitch:6,
  props:[['anchorpost',{at:[-1.05,0,.25]}],['band',{pts:[[-1.05,1.18,.25],'handR','handL'],slack0:.9}]],
  pose:{foot:{x:.08,yaw:6},fin:.85,th:[.6,.5,0]},
  keys:[
   [0,{handR:{p:[-.035,1.18,.24],f:[0,0,1],n:[1,0,0],pole:[-.6,-.6,-.3]},handL:{p:[.035,1.18,.24],f:[0,0,1],n:[-1,0,0],pole:[.6,-.6,-.3]},eff:.2},0],
   [.8,{handR:{p:[-.035,1.18,.24],f:[0,0,1],n:[1,0,0],pole:[-.6,-.6,-.3]},handL:{p:[.035,1.18,.24],f:[0,0,1],n:[-1,0,0],pole:[.6,-.6,-.3]},eff:.35},1],
   [2.2,{handR:{p:[-.035,1.18,.54],f:[0,0,1],n:[1,0,0],pole:[-.6,-.6,-.2]},handL:{p:[.035,1.18,.54],f:[0,0,1],n:[-1,0,0],pole:[.6,-.6,-.2]},eff:1},2],
   [4.2,{handR:{p:[-.035,1.18,.54],f:[0,0,1],n:[1,0,0],pole:[-.6,-.6,-.2]},handL:{p:[.035,1.18,.54],f:[0,0,1],n:[-1,0,0],pole:[.6,-.6,-.2]},eff:1},3],
   [5.8,{handR:{p:[-.035,1.18,.24],f:[0,0,1],n:[1,0,0],pole:[-.6,-.6,-.3]},handL:{p:[.035,1.18,.24],f:[0,0,1],n:[-1,0,0],pole:[.6,-.6,-.3]},eff:.2},3]
  ]},

 'core-side-plank-full':{base:'sideR',side:true,on:'all',yaw:20,pitch:12,
  keys:[
   [0,{root:{roll:72},hip:[0,-18,0],kn:4,shR:[24,62,0],elR:102,shL:[0,14,0],elL:18,cer:[0,-12,0],eff:.15},0],
   [1.6,{root:{roll:78},hip:[0,0,0],kn:4,shR:[0,82,0],elR:90,shL:[0,12,0],elL:15,lum:[0,4,0],cer:[0,-8,0],eff:1},1],
   [3.8,{root:{roll:78},hip:[0,0,0],kn:4,shR:[0,82,0],elR:90,shL:[0,12,0],elL:15,lum:[0,4,0],cer:[0,-8,0],eff:1},2],
   [5.4,{root:{roll:72},hip:[0,-18,0],kn:4,shR:[24,62,0],elR:102,shL:[0,14,0],elL:18,cer:[0,-12,0],eff:.15},3]
  ]},

 'core-plank-shoulder-tap':{base:'plank',alt:true,yaw:42,pitch:14,
  pose:{root:{y:-.46},foot:{x:.10,z:-.92,heel:66}},
  keys:[
   [0,{handR:{p:[-.19,0,.52],f:[0,0,1],n:[0,-1,0],pole:[-.5,.1,-1]},eff:.3},0],
   [1.5,{handR:{p:[.16,.55,.41],f:[0,1,0],n:[0,-.5,-.86],pole:[-.4,-1,-.3]},lum:[2,0,0],eff:1},1],
   [2.2,{handR:{p:[.16,.55,.41],f:[0,1,0],n:[0,-.5,-.86],pole:[-.4,-1,-.3]},lum:[2,0,0],eff:1},2],
   [3.6,{handR:{p:[-.19,0,.52],f:[0,0,1],n:[0,-1,0],pole:[-.5,.1,-1]},eff:.3},3]
  ]},

 'core-reverse-crunch':{base:'supine',yaw:82,pitch:10,
  pose:{sh:[0,20,0],el:14,pro:70,hip:[85,5,0],kn:105,an:[-10,0]},
  keys:[
   [0,{eff:.15},0],
   [1.6,{root:{pitch:-108},lum:[14,0,0],tho:[4,0,0],hip:[116,5,0],kn:114,eff:1},1],
   [2.5,{root:{pitch:-108},lum:[14,0,0],tho:[4,0,0],hip:[116,5,0],kn:114,eff:1},2],
   [4.6,{eff:.15},3]
  ]},

 'bal-single-leg-eyes-closed':{base:'stand',side:true,yaw:35,pitch:6,
  props:[['table',{at:[0,0,.48],w:1.1,d:.42,h:.88}]],
  pose:{hand:{p:[-.16,.91,.28],f:[0,0,1],n:[0,-1,0],pole:[-.4,-.7,-.4]}},
  keys:[
   [0,{foot:{x:.04}},0],
   [1.2,{footR:{x:.04,y:.10,z:-.08,heel:-14},footL:{x:.04}},1],
   [3.6,{footR:{x:.04,y:.10,z:-.08,heel:-14},footL:{x:.04},head:[4,0,0]},2],
   [4.8,{foot:{x:.04}},3]
  ]},

 'bal-cushion-stand':{base:'stand',yaw:32,pitch:6,
  props:[['cushion',{at:[0,0,.02]}],['table',{at:[0,0,.50],w:1.1,d:.42,h:.94}]],
  pose:{hand:{p:[-.16,.96,.30],f:[0,0,1],n:[0,-1,0],pole:[-.4,-.7,-.4]}},
  keys:[
   [0,{root:{y:.065},foot:{x:.03,y:.065,z:.02}},0],
   [1.2,{root:{y:.065,roll:1.5},foot:{x:.03,y:.065,z:.02}},1],
   [2.2,{root:{y:.065,roll:-1.5},foot:{x:.03,y:.065,z:.02}},2],
   [3.5,{root:{y:.065},footR:{x:.03,y:.15,z:.02,heel:-10},footL:{x:.03,y:.065,z:.02}},3],
   [4.6,{root:{y:.065},footR:{x:.03,y:.15,z:.02,heel:-10},footL:{x:.03,y:.065,z:.02}},3],
   [5.8,{root:{y:.065},foot:{x:.03,y:.065,z:.02}},0]
  ]},

 'bal-step-over':{base:'stand',yaw:58,pitch:8,
  props:[['towelroll',{at:[0,.045,.07]}],['table',{at:[-.50,0,.08],w:.42,d:1.6,h:.88}]],
  pose:{shL:[0,12,0],elL:18},
  keys:[
   [0,{root:{z:-.14,y:-.01},foot:{z:-.14},handR:{p:[-.29,.90,-.08],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.6,-.3]}},0],
   [.9,{root:{z:-.03,y:-.04},footR:{y:.22,z:.06,heel:12},footL:{z:-.14},handR:{p:[-.29,.90,.02],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.6,-.3]}},1],
   [1.7,{root:{z:.07,y:-.05},footR:{y:0,z:.28},footL:{z:-.14},handR:{p:[-.29,.90,.12],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.6,-.3]}},1],
   [2.6,{root:{z:.18,y:-.04},footR:{y:0,z:.28},footL:{y:.22,z:.06,heel:14},handR:{p:[-.29,.90,.22],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.6,-.3]}},1],
   [3.4,{root:{z:.28,y:-.01},footR:{y:0,z:.28},footL:{y:0,z:.28},handR:{p:[-.29,.90,.30],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.6,-.3]}},3],
   [4.3,{root:{z:.18,y:-.04},footR:{y:0,z:.28},footL:{y:.22,z:.06,heel:12},handR:{p:[-.29,.90,.22],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.6,-.3]}},2],
   [5.1,{root:{z:.07,y:-.05},footR:{y:0,z:.28},footL:{y:0,z:-.14},handR:{p:[-.29,.90,.12],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.6,-.3]}},2],
   [6.0,{root:{z:-.03,y:-.04},footR:{y:.22,z:.06,heel:12},footL:{y:0,z:-.14},handR:{p:[-.29,.90,.02],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.6,-.3]}},2],
   [6.8,{root:{z:-.14,y:-.01},foot:{z:-.14},handR:{p:[-.29,.90,-.08],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.6,-.3]}},0]
  ]},

 'breath-huff':{base:'sit',yaw:28,pitch:6,frame:'head|C\\d|T\\d|chest|hum|L\\d|pelvis',
  pose:{sh:[55,22,0],el:75,pro:70},
  keys:[
   [0,{chest:0,ribs:0,belly:0,jaw:0,eff:.1},0],
   [1.2,{chest:.7,ribs:.6,belly:.7,jaw:0,eff:.3},0],
   [1.7,{chest:.1,ribs:.1,belly:.1,jaw:18,tho:[6,0,0],eff:1},1],
   [2.3,{chest:.4,ribs:.3,belly:.4,jaw:6,tho:[0,0,0],eff:.3},2],
   [2.8,{chest:0,ribs:0,belly:0,jaw:18,tho:[7,0,0],eff:1},2],
   [3.8,{chest:.3,ribs:.25,belly:.3,jaw:0,tho:[0,0,0],eff:.2},3],
   [5.0,{chest:0,ribs:0,belly:0,jaw:0,tho:[0,0,0],eff:.1},0]
  ]},

 'breath-paced-walking':{base:'stand',flow:true,yaw:52,pitch:6,
  keys:[
   [0,{chest:0,ribs:0,belly:0,foot:{},sh:[8,8,0],el:14,eff:.15},0],
   [1.3,{chest:.8,ribs:.7,belly:.8,foot:{},sh:[8,8,0],el:14,eff:1},0],
   [2.0,{chest:.55,ribs:.5,belly:.55,root:{y:-.015},footR:{y:.04,z:.20,heel:-12},footL:{z:-.16,heel:16},shR:[-14,10,0],elR:18,shL:[24,14,0],elL:24,eff:.6},1],
   [2.9,{chest:.3,ribs:.25,belly:.3,root:{y:-.015},footR:{z:-.16,heel:16},footL:{y:.04,z:.20,heel:-12},shR:[24,14,0],elR:24,shL:[-14,10,0],elL:18,eff:.4},1],
   [3.8,{chest:0,ribs:0,belly:0,root:{y:-.015},footR:{y:.04,z:.20,heel:-12},footL:{z:-.16,heel:16},shR:[-14,10,0],elR:18,shL:[24,14,0],elL:24,eff:.25},2],
   [4.7,{chest:.6,ribs:.5,belly:.6,root:{y:0},foot:{},sh:[8,8,0],el:14,eff:.8},3],
   [5.6,{chest:0,ribs:0,belly:0,foot:{},sh:[8,8,0],el:14,eff:.15},0]
  ]},

 'core-bear-hold':{base:'quad',yaw:75,pitch:10,
  pose:{hand:{p:[-.17,0,.31],f:[-.1,0,1],n:[0,-1,0],pole:[-.6,0,-1]}},
  keys:[
   [0,{an:[-46,0],toe:28,hal:28,eff:.15},0],
   [1.4,{root:{y:-.355,z:-.26,pitch:84},hip:[76,0,0],kn:82,an:[-28,0],toe:42,hal:42,lum:[5,0,0],eff:1},1],
   [3.4,{root:{y:-.355,z:-.26,pitch:84},hip:[76,0,0],kn:82,an:[-28,0],toe:42,hal:42,lum:[5,0,0],eff:1},2],
   [4.8,{an:[-46,0],toe:28,hal:28,eff:.15},3]
  ]},

 'core-standing-side-bend':{base:'stand',alt:true,yaw:10,pitch:4,
  pose:{foot:{x:.06,yaw:4}},
  keys:[
   [0,{sh:[0,8,0],el:10,eff:.1},0],
   [1.8,{lum:[0,-18,0],tho:[0,-14,0],cer:[0,-6,0],shR:[0,28,0],elR:8,shL:[0,14,0],elL:14,effR:1,effL:-.6},1],
   [2.8,{lum:[0,-18,0],tho:[0,-14,0],cer:[0,-6,0],shR:[0,28,0],elR:8,shL:[0,14,0],elL:14,effR:1,effL:-.6},2],
   [4.6,{sh:[0,8,0],el:10,eff:.1},3]
  ]},

 'breath-basal-expansion':{base:'sit',side:true,yaw:26,pitch:6,frame:'head|C\\d|T\\d|chest|hum|ulna|hand',
  pose:{shL:[55,22,0],elL:75,proL:70},
  keys:[
   [0,{ribs:0,chest:0,belly:0,handR:{p:[-.15,.74,.01],f:[0,0,1],n:[1,0,0],pole:[-1,-.3,-.4]},eff:.1},0],
   [2.0,{ribs:1,chest:.4,belly:.4,handR:{p:[-.164,.745,.01],f:[0,0,1],n:[1,0,0],pole:[-1,-.3,-.4]},effR:1,effL:.5},1],
   [4.2,{ribs:1,chest:.4,belly:.4,handR:{p:[-.164,.745,.01],f:[0,0,1],n:[1,0,0],pole:[-1,-.3,-.4]},effR:1,effL:.5},2],
   [6.4,{ribs:0,chest:0,belly:0,handR:{p:[-.15,.74,.01],f:[0,0,1],n:[1,0,0],pole:[-1,-.3,-.4]},eff:.1},3]
  ]},

 'breath-positions-of-ease':{base:'sit',yaw:65,pitch:10,
  pose:{lum:[18,0,0],tho:[14,0,0],cer:[10,0,0],head:[6,0,0],gir:[-8,6],hand:{p:[-.09,.49,.32],f:[.3,0,.95],n:[0,-1,0],pole:[-.5,.4,-.3]}},
  keys:[
   [0,{chest:0,ribs:0,belly:0,jaw:0,eff:.15},0],
   [1.8,{chest:.5,ribs:.5,belly:.7,jaw:0,eff:.8},1],
   [4.8,{chest:0,ribs:0,belly:0,jaw:3,eff:.2},2],
   [6.0,{chest:.2,ribs:.2,belly:.3,jaw:0,eff:.3},3],
   [7.2,{chest:0,ribs:0,belly:0,jaw:0,eff:.15},0]
  ]},

 'core-plank-leg-lift':{base:'elbowplank',alt:true,yaw:78,pitch:10,
  keys:[
   [0,{foot:{z:-.99,heel:72,pole:[0,-1,0]},eff:.3},0],
   [1.5,{footR:{y:.20,z:-.95,heel:78,pole:[0,-1,0]},footL:{z:-.99,heel:72,pole:[0,-1,0]},lum:[3,0,0],eff:1},1],
   [2.4,{footR:{y:.20,z:-.95,heel:78,pole:[0,-1,0]},footL:{z:-.99,heel:72,pole:[0,-1,0]},lum:[3,0,0],eff:1},2],
   [3.8,{foot:{z:-.99,heel:72,pole:[0,-1,0]},eff:.3},3]
  ]},

 'core-side-plank-hip-dip':{base:'sideR',side:true,on:'all',yaw:20,pitch:12,
  keys:[
   [0,{root:{roll:78},hip:[0,0,0],kn:4,shR:[0,82,0],elR:90,shL:[0,12,0],elL:15,lum:[0,4,0],cer:[0,-8,0],eff:.5},0],
   [1.6,{root:{roll:68},hipR:[0,-16,0],hipL:[0,14,0],kn:4,shR:[0,78,0],elR:90,shL:[0,14,0],elL:18,lum:[0,10,0],cer:[0,-12,0],eff:.85},1],
   [3.2,{root:{roll:78},hip:[0,0,0],kn:4,shR:[0,82,0],elR:90,shL:[0,12,0],elL:15,lum:[0,4,0],cer:[0,-8,0],eff:1},2],
   [4.0,{root:{roll:78},hip:[0,0,0],kn:4,shR:[0,82,0],elR:90,shL:[0,12,0],elL:15,lum:[0,4,0],cer:[0,-8,0],eff:.6},3]
  ]},

 'bal-tandem-walk':{base:'stand',flow:true,yaw:52,pitch:6,
  props:[['table',{at:[-.50,0,.1],w:.42,d:2.2,h:.88}],['tape',{at:[0,0,.1],len:2.0}]],
  pose:{shL:[0,12,0],elL:18},
  keys:[
   [0,{root:{z:-.26,y:-.02},footR:{x:-.08,z:-.26},footL:{x:-.08,z:-.26},handR:{p:[-.29,.90,-.20],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.6,-.3]}},0],
   [.9,{root:{z:-.18,y:-.045},footR:{x:-.08,y:.05,z:-.16,heel:8},footL:{x:-.08,z:-.26},handR:{p:[-.29,.90,-.12],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.6,-.3]}},1],
   [1.7,{root:{z:-.10,y:-.045},footR:{x:-.08,z:-.08},footL:{x:-.08,z:-.26},handR:{p:[-.29,.90,-.04],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.6,-.3]}},1],
   [2.6,{root:{z:0,y:-.045},footR:{x:-.08,z:-.08},footL:{x:-.08,y:.05,z:0,heel:8},handR:{p:[-.29,.90,.06],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.6,-.3]}},2],
   [3.4,{root:{z:.10,y:-.045},footR:{x:-.08,z:-.08},footL:{x:-.08,z:.10},handR:{p:[-.29,.90,.16],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.6,-.3]}},2],
   [4.3,{root:{z:.18,y:-.045},footR:{x:-.08,y:.05,z:.18,heel:8},footL:{x:-.08,z:.10},handR:{p:[-.29,.90,.24],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.6,-.3]}},2],
   [5.1,{root:{z:.26,y:-.045},footR:{x:-.08,z:.28},footL:{x:-.08,z:.10},handR:{p:[-.29,.90,.32],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.6,-.3]}},3],
   [6.0,{root:{z:.18,y:-.045},footR:{x:-.08,y:.05,z:.16,heel:8},footL:{x:-.08,z:.10},handR:{p:[-.29,.90,.24],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.6,-.3]}},3],
   [6.9,{root:{z:0,y:-.045},footR:{x:-.08,z:-.08},footL:{x:-.08,y:.05,z:0,heel:8},handR:{p:[-.29,.90,.06],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.6,-.3]}},3],
   [7.8,{root:{z:-.18,y:-.045},footR:{x:-.08,y:.05,z:-.16,heel:8},footL:{x:-.08,z:-.26},handR:{p:[-.29,.90,-.12],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.6,-.3]}},3],
   [8.6,{root:{z:-.26,y:-.02},footR:{x:-.08,z:-.26},footL:{x:-.08,z:-.26},handR:{p:[-.29,.90,-.20],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.6,-.3]}},0]
  ]},

 'bal-single-leg-reach':{base:'stand',side:true,yaw:35,pitch:8,
  props:[['table',{at:[.48,0,.05],w:.42,d:1.1,h:.88}]],
  pose:{handL:{p:[.28,.90,.12],f:[0,0,1],n:[0,-1,0],pole:[.6,-.6,-.3]},shR:[0,12,0],elR:18,footL:{x:.02}},
  keys:[
   [0,{footR:{x:.02,y:.08,z:0,heel:-10}},0],
   [1.2,{root:{y:-.06,z:.02},footR:{x:.02,y:0,z:.32,heel:-16}},1],
   [2.2,{root:{y:0,z:0},footR:{x:.02,y:.08,z:0,heel:-10}},2],
   [3.4,{root:{y:-.07,x:0},footR:{x:.26,y:0,z:0,heel:-12}},3],
   [4.4,{root:{y:0,x:0},footR:{x:.02,y:.08,z:0,heel:-10}},2],
   [5.6,{root:{y:-.06,z:-.02},footR:{x:.02,y:0,z:-.30,heel:24}},3],
   [6.8,{root:{y:0,z:0},footR:{x:.02,y:.08,z:0,heel:-10}},0]
  ]},

 'breath-breath-stacking':{base:'sit',yaw:30,pitch:6,frame:'head|C\\d|T\\d|chest|hum',
  pose:{sh:[55,22,0],el:75,pro:70},
  keys:[
   [0,{chest:0,ribs:0,belly:0,eff:.1},0],
   [1.1,{chest:.45,ribs:.45,belly:.45,eff:.5},0],
   [1.5,{chest:.45,ribs:.45,belly:.45,eff:.5},0],
   [2.3,{chest:.75,ribs:.75,belly:.75,eff:.75},1],
   [2.7,{chest:.75,ribs:.75,belly:.75,eff:.75},1],
   [3.5,{chest:1,ribs:1,belly:1,eff:1},2],
   [4.5,{chest:1,ribs:1,belly:1,eff:1},3],
   [6.8,{chest:0,ribs:0,belly:0,eff:.1},3]
  ]},

 'breath-side-bend-breathing':{base:'sit',alt:true,yaw:14,pitch:5,
  pose:{shL:[55,22,0],elL:75,proL:70},
  keys:[
   [0,{ribs:0,chest:0,handR:{p:[-.06,1.31,.02],f:[.9,.2,0],n:[0,-1,0],pole:[-1,.2,-.2]},eff:.1},0],
   [2.0,{lum:[0,12,0],tho:[0,16,0],cer:[0,4,0],ribs:1,chest:.5,handR:{p:[.14,1.26,.02],f:[.85,-.3,0],n:[.45,-.89,0],pole:[-.9,.5,-.2]},effR:-1},1],
   [3.2,{lum:[0,12,0],tho:[0,16,0],cer:[0,4,0],ribs:1,chest:.5,handR:{p:[.14,1.26,.02],f:[.85,-.3,0],n:[.45,-.89,0],pole:[-.9,.5,-.2]},effR:-1},2],
   [5.2,{ribs:0,chest:0,handR:{p:[-.06,1.31,.02],f:[.9,.2,0],n:[0,-1,0],pole:[-1,.2,-.2]},eff:.1},3]
  ]},

 'bal-sideways-walk':{base:'stand',yaw:12,pitch:6,
  props:[['table',{at:[0,0,.48],w:1.8,d:.42,h:.88}]],
  keys:[
   [0,{root:{x:-.20,y:-.01},footR:{x:.20},footL:{x:-.20},handR:{p:[-.37,.90,.28],f:[0,0,1],n:[0,-1,0],pole:[-.4,-.7,-.4]},handL:{p:[-.03,.90,.28],f:[0,0,1],n:[0,-1,0],pole:[.4,-.7,-.4]}},0],
   [.7,{root:{x:-.10,y:-.035},footR:{x:.20},footL:{x:0,y:.06},handR:{p:[-.27,.90,.28],f:[0,0,1],n:[0,-1,0],pole:[-.4,-.7,-.4]},handL:{p:[.07,.90,.28],f:[0,0,1],n:[0,-1,0],pole:[.4,-.7,-.4]}},1],
   [1.4,{root:{x:0,y:-.03},footR:{x:.04,y:.05},footL:{x:0},handR:{p:[-.17,.90,.28],f:[0,0,1],n:[0,-1,0],pole:[-.4,-.7,-.4]},handL:{p:[.17,.90,.28],f:[0,0,1],n:[0,-1,0],pole:[.4,-.7,-.4]}},1],
   [2.0,{root:{x:0,y:-.01},footR:{x:0},footL:{x:0},handR:{p:[-.17,.90,.28],f:[0,0,1],n:[0,-1,0],pole:[-.4,-.7,-.4]},handL:{p:[.17,.90,.28],f:[0,0,1],n:[0,-1,0],pole:[.4,-.7,-.4]}},1],
   [2.7,{root:{x:.10,y:-.035},footR:{x:0},footL:{x:.20,y:.06},handR:{p:[-.07,.90,.28],f:[0,0,1],n:[0,-1,0],pole:[-.4,-.7,-.4]},handL:{p:[.27,.90,.28],f:[0,0,1],n:[0,-1,0],pole:[.4,-.7,-.4]}},2],
   [3.4,{root:{x:.20,y:-.01},footR:{x:-.20},footL:{x:.20},handR:{p:[.03,.90,.28],f:[0,0,1],n:[0,-1,0],pole:[-.4,-.7,-.4]},handL:{p:[.37,.90,.28],f:[0,0,1],n:[0,-1,0],pole:[.4,-.7,-.4]}},2],
   [4.1,{root:{x:.10,y:-.035},footR:{x:0,y:.06},footL:{x:.20},handR:{p:[-.07,.90,.28],f:[0,0,1],n:[0,-1,0],pole:[-.4,-.7,-.4]},handL:{p:[.27,.90,.28],f:[0,0,1],n:[0,-1,0],pole:[.4,-.7,-.4]}},3],
   [4.8,{root:{x:0,y:-.01},footR:{x:0},footL:{x:0},handR:{p:[-.17,.90,.28],f:[0,0,1],n:[0,-1,0],pole:[-.4,-.7,-.4]},handL:{p:[.17,.90,.28],f:[0,0,1],n:[0,-1,0],pole:[.4,-.7,-.4]}},3],
   [5.5,{root:{x:-.10,y:-.035},footR:{x:.20,y:.06},footL:{x:0},handR:{p:[-.27,.90,.28],f:[0,0,1],n:[0,-1,0],pole:[-.4,-.7,-.4]},handL:{p:[.07,.90,.28],f:[0,0,1],n:[0,-1,0],pole:[.4,-.7,-.4]}},3],
   [6.2,{root:{x:-.20,y:-.01},footR:{x:.20},footL:{x:-.20},handR:{p:[-.37,.90,.28],f:[0,0,1],n:[0,-1,0],pole:[-.4,-.7,-.4]},handL:{p:[-.03,.90,.28],f:[0,0,1],n:[0,-1,0],pole:[.4,-.7,-.4]}},0]
  ]},

 'breath-diaphragm-sniff':{base:'sit',yaw:35,pitch:6,frame:'head|C\\d|T\\d|chest|hum|ulna|hand|L\\d',
  pose:{shL:[55,22,0],elL:75,proL:70},
  keys:[
   [0,{belly:0,chest:0,handR:{p:[0,.74,.13],f:[1,0,-.15],n:[0,0,-1],pole:[-.7,-.5,-.4]},eff:.1},0],
   [.4,{belly:.35,chest:.1,handR:{p:[0,.74,.138],f:[1,0,-.15],n:[0,0,-1],pole:[-.7,-.5,-.4]},eff:.4},1],
   [.65,{belly:.32,chest:.1,handR:{p:[0,.74,.137],f:[1,0,-.15],n:[0,0,-1],pole:[-.7,-.5,-.4]},eff:.35},1],
   [1.0,{belly:.68,chest:.2,handR:{p:[0,.74,.146],f:[1,0,-.15],n:[0,0,-1],pole:[-.7,-.5,-.4]},eff:.7},2],
   [1.25,{belly:.64,chest:.2,handR:{p:[0,.74,.145],f:[1,0,-.15],n:[0,0,-1],pole:[-.7,-.5,-.4]},eff:.65},2],
   [1.6,{belly:1,chest:.3,handR:{p:[0,.74,.154],f:[1,0,-.15],n:[0,0,-1],pole:[-.7,-.5,-.4]},eff:1},2],
   [3.8,{belly:0,chest:0,handR:{p:[0,.74,.13],f:[1,0,-.15],n:[0,0,-1],pole:[-.7,-.5,-.4]},eff:.1},3]
  ]},

 'core-standing-brace-march':{base:'stand',alt:true,yaw:45,pitch:6,
  pose:{sh:[10,10,0],el:16},
  keys:[
   [0,{foot:{x:.04},eff:.3},0],
   [.8,{foot:{x:.04},chest:.35,belly:.2,eff:.6},1],
   [2.0,{footR:{x:.04,y:.40,z:.38,heel:-12},footL:{x:.04},lum:[2,0,0],eff:1},2],
   [2.5,{footR:{x:.04,y:.40,z:.38,heel:-12},footL:{x:.04},lum:[2,0,0],eff:1},2],
   [3.7,{foot:{x:.04},eff:.4},3]
  ]},

 /* Extra exercises with info */
 'breath-spirometer':{base:'sit',yaw:32,pitch:8,frame:'head|C\\d|T\\d|chest|hum|ulna|hand',
  info:{name:'Incentive spirometer breathing',region:'breathing',goal:'Encourages slow, deep breaths to open the lower airways.',steps:['Sit upright holding the breathing trainer level in front of you.','Place the mouthpiece gently between your lips and take a slow, deep breath in.','Watch the balls rise as you keep breathing in smoothly.','Hold for a moment, then breathe out slowly and relax.'],cautions:'Rest between breaths if you feel lightheaded.',sets:2,reps:6,holdSeconds:3,perDay:3,muscles:['m_diaphragm','m_external_intercostal_muscles'],equipment:['Breathing trainer']},
  props:[['spirometer',{at:[0,1.08,.28]}]],
  pose:{hand:{p:[-.07,1.08,.28],f:[0,0,1],n:[1,0,0],pole:[-.6,-.6,-.3]},fin:.75,th:[.5,.5,0]},
  keys:[
   [0,{puff:0,chest:0,ribs:0,belly:0,eff:.1},0],
   [2.2,{puff:.95,chest:.8,ribs:.7,belly:.8,eff:1},1],
   [3.4,{puff:.95,chest:.8,ribs:.7,belly:.8,eff:1},2],
   [5.8,{puff:0,chest:0,ribs:0,belly:0,eff:.1},3]
  ]},

 'bal-bosu-stand':{base:'stand',yaw:35,pitch:8,
  info:{name:'Half ball balance stand',region:'balance',goal:'Challenges ankle and core balance on an unstable surface.',steps:['Place the half ball dome-side up beside a counter.','Step onto the centre with both feet, knees slightly bent.','Keep your eyes ahead and hold steady.','Step off carefully when finished.'],cautions:'Keep a sturdy counter within reach.',sets:3,reps:1,holdSeconds:20,perDay:2,muscles:['m_gluteus_medius_muscle','m_tibialis_anterior_muscle','m_fibularis_longus_muscle'],equipment:['Half ball']},
  props:[['bosu',{at:[0,0,.02]}],['table',{at:[0,0,.44],w:1.1,d:.42,h:1.06}]],
  pose:{hand:{p:[-.16,1.08,.25],f:[0,0,1],n:[0,-1,0],pole:[-.4,-.7,-.4]}},
  keys:[
   [0,{root:{y:.215},foot:{x:.01,y:.225,z:.02},eff:.4},0],
   [1.4,{root:{y:.215,roll:1.5},foot:{x:.01,y:.225,z:.02},eff:.9},1],
   [3.2,{root:{y:.215,roll:-1.5},foot:{x:.01,y:.225,z:.02},eff:1},2],
   [4.6,{root:{y:.215},foot:{x:.01,y:.225,z:.02},eff:.4},3]
  ]},

 'gait-parallel-bars':{base:'stand',flow:true,yaw:52,pitch:8,
  info:{name:'Parallel bars walking',region:'balance',goal:'Builds a steady, upright walking pattern with support on both sides.',steps:['Stand between the parallel bars, holding one bar in each hand.','Step one foot forward, heel striking first.','Bring the other foot smoothly past it, keeping tall.','Walk steadily along the bars.'],cautions:'Avoid leaning heavily onto your arms.',sets:2,reps:6,holdSeconds:0,perDay:2,muscles:['m_gluteus_medius_muscle','m_gluteus_maximus_muscle','m_tibialis_anterior_muscle'],equipment:['Parallel bars']},
  props:[['bars',{at:[0,0,0]}]],
  pose:{hand:{p:[-.31,.89,.12],f:[0,0,1],n:[1,0,0],pole:[-.6,-.5,-.3]},fin:.85,th:[.6,.6,0]},
  keys:[
   [0,{root:{y:-.015},footR:{y:0,z:.24,heel:-16},footL:{y:0,z:-.22,heel:22},eff:.6},1],
   [.7,{root:{y:0},footR:{y:0,z:0,heel:0},footL:{y:.06,z:0,heel:-8},eff:.8},2],
   [1.4,{root:{y:-.015},footR:{y:0,z:-.22,heel:22},footL:{y:0,z:.24,heel:-16},eff:.6},2],
   [2.1,{root:{y:0},footR:{y:.06,z:0,heel:-8},footL:{y:0,z:0,heel:0},eff:.8},3],
   [2.8,{root:{y:-.015},footR:{y:0,z:.24,heel:-16},footL:{y:0,z:-.22,heel:22},eff:.6},1]
  ]},

 'gait-walker':{base:'stand',flow:true,yaw:52,pitch:8,
  info:{name:'Walking with a frame',region:'balance',goal:'Supports steady walking with a walking frame.',steps:['Stand inside the walking frame, holding both handgrips.','Keep the frame level in front of you at arm’s length.','Step one foot forward, then bring the other foot smoothly through.','Look ahead and take even steps.'],cautions:'Make sure all four legs of the frame rest firmly on the floor.',sets:2,reps:6,holdSeconds:0,perDay:2,muscles:['m_gluteus_medius_muscle','m_tibialis_anterior_muscle'],equipment:['Walking frame']},
  props:[['walker',{at:[0,0,.16],h:.88}]],
  pose:{hand:{p:[-.26,.89,.16],f:[0,0,1],n:[1,0,0],pole:[-.6,-.5,-.3]},fin:.85,th:[.6,.6,0]},
  keys:[
   [0,{root:{y:-.015},footR:{y:0,z:.20,heel:-14},footL:{y:0,z:-.18,heel:18},eff:.6},0],
   [.8,{root:{y:0},footR:{y:0,z:0,heel:0},footL:{y:.06,z:0,heel:-8},eff:.8},1],
   [1.6,{root:{y:-.015},footR:{y:0,z:-.18,heel:18},footL:{y:0,z:.20,heel:-14},eff:.6},2],
   [2.4,{root:{y:0},footR:{y:.06,z:0,heel:-8},footL:{y:0,z:0,heel:0},eff:.8},3],
   [3.2,{root:{y:-.015},footR:{y:0,z:.20,heel:-14},footL:{y:0,z:-.18,heel:18},eff:.6},0]
  ]},

 'gait-crutch':{base:'stand',flow:true,yaw:50,pitch:8,
  info:{name:'Forearm crutch walking',region:'balance',goal:'Builds a safe, rhythmic walking pattern with forearm crutches.',steps:['Place your forearms in the cuffs and hold the handgrips firmly.','Move both crutches forward together a comfortable step length.','Step one foot forward between the crutches, then bring the other through.','Keep your chest upright and look ahead.'],cautions:'Make sure the crutch tips do not slip on wet floors.',sets:2,reps:6,holdSeconds:0,perDay:2,muscles:['m_gluteus_medius_muscle','m_tibialis_anterior_muscle','m_latissimus_dorsi_muscle'],equipment:['Crutches']},
  props:[['crutch',{side:'R'}],['crutch',{side:'L'}]],
  pose:{fin:.85,th:[.6,.6,0]},
  keys:[
   [0,{root:{y:-.015},hand:{p:[-.24,.91,.18],f:[0,-.05,1],n:[1,0,0],pole:[-.3,.2,-1]},footR:{y:0,z:.18,heel:-12},footL:{y:0,z:-.18,heel:16},eff:.6},0],
   [.8,{root:{y:0},hand:{p:[-.24,.96,.24],f:[0,-.05,1],n:[1,0,0],pole:[-.3,.2,-1]},footR:{y:0,z:0,heel:0},footL:{y:.06,z:0,heel:-8},eff:.8},1],
   [1.6,{root:{y:-.015},hand:{p:[-.24,.91,.18],f:[0,-.05,1],n:[1,0,0],pole:[-.3,.2,-1]},footR:{y:0,z:-.18,heel:16},footL:{y:0,z:.18,heel:-12},eff:.6},2],
   [2.4,{root:{y:0},hand:{p:[-.24,.96,.24],f:[0,-.05,1],n:[1,0,0],pole:[-.3,.2,-1]},footR:{y:.06,z:0,heel:-8},footL:{y:0,z:0,heel:0},eff:.8},3],
   [3.2,{root:{y:-.015},hand:{p:[-.24,.91,.18],f:[0,-.05,1],n:[1,0,0],pole:[-.3,.2,-1]},footR:{y:0,z:.18,heel:-12},footL:{y:0,z:-.18,heel:16},eff:.6},0]
  ]}
};
