/* Lower back and hip physiotherapy exercises (plus ball exercises). */
export default {
'lb-pelvic-tilt':{base:'crook',yaw:95,pitch:12,
 pose:{foot:{x:.02,z:.42},lum:[-6,0,0],tho:[6,0,0]},
 keys:[
  [0,{root:{pitch:-86},lum:[-6,0,0],tho:[6,0,0],eff:.05},0],
  [1.6,{root:{pitch:-98},lum:[12,0,0],tho:[-4,0,0],eff:1},1],
  [3.8,{root:{pitch:-98},lum:[12,0,0],tho:[-4,0,0],chest:.3,eff:.9},2],
  [5.4,{root:{pitch:-86},lum:[-6,0,0],tho:[6,0,0],eff:.05},3]]},

'lb-knee-to-chest':{base:'crook',yaw:-95,pitch:15,side:true,
 pose:{footL:{x:.02,z:.38},footR:null,hipR:[50,2,0],knR:102,anR:[-24,0],
  hand:{p:[-.23,.04,.02],f:[0,0,1],n:[0,-1,0],pole:[-.4,.2,-.9]}},
 keys:[
  [0,{effR:0},0],
  [1.8,{hipR:[112,4,0],knR:118,anR:[-15,0],lum:[10,0,0],
   handR:{p:[-.14,.28,-.03],f:[1,0,.2],n:[0,-.3,.95],pole:[-.6,-.2,-.4]},
   handL:{p:[-.02,.28,-.03],f:[-1,0,.2],n:[0,-.3,.95],pole:[.6,-.2,-.4]},effR:-1},1],
  [3.8,{hipR:[112,4,0],knR:118,anR:[-15,0],lum:[10,0,0],
   handR:{p:[-.14,.28,-.03],f:[1,0,.2],n:[0,-.3,.95],pole:[-.6,-.2,-.4]},
   handL:{p:[-.02,.28,-.03],f:[-1,0,.2],n:[0,-.3,.95],pole:[.6,-.2,-.4]},effR:-1},2],
  [5.6,{effR:0},3]]},

'lb-cat-camel':{base:'quad',yaw:85,pitch:10,
 keys:[
  [0,{eff:.1},0],
  [1.8,{root:{y:-.425,z:-.28,pitch:70},hip:[70,0,0],lum:[24,0,0],tho:[20,0,0],cer:[16,0,0],head:[6,0,0],eff:.85},1],
  [4.0,{root:{y:-.425,z:-.28,pitch:102},hip:[102,0,0],lum:[-22,0,0],tho:[-14,0,0],cer:[-24,0,0],head:[-10,0,0],eff:.85},2],
  [5.8,{eff:.1},3]]},

'lb-child-pose':{base:'kneel',yaw:85,pitch:15,noBase:true,
 props:[['mat',{at:[0,0,.25],len:2.1}]],
 keys:[
  [0,{root:{pitch:0},kn:99,hip:[0,6,0],lum:[0,0,0],sh:[0,8,0],el:12,eff:0},0],
  [1.8,{root:{pitch:70},kn:136,hip:[116,12,0],lum:[20,0,0],tho:[14,0,0],cer:[8,0,0],head:[8,0,0],sh:[86,162,0],el:6,pro:75,eff:-.8},1],
  [3.8,{root:{pitch:72},kn:138,hip:[120,12,0],lum:[22,0,0],tho:[16,0,0],cer:[10,0,0],head:[10,0,0],sh:[86,165,0],el:6,pro:75,chest:.35,eff:-1},2],
  [5.8,{root:{pitch:0},kn:99,hip:[0,6,0],lum:[0,0,0],sh:[0,8,0],el:12,eff:0},3]]},

'hip-clamshell':{base:'sideL',yaw:0,pitch:26,side:true,
 pose:{hipR:[55,0,0],knR:85,anR:[-10,0],hipL:[55,0,0],knL:85,anL:[-10,0]},
 keys:[
  [0,{effR:.1},0],
  [1.6,{hipR:[55,36,38],knR:85,anR:[-10,0],effR:1},1],
  [2.4,{hipR:[55,36,38],knR:85,anR:[-10,0],effR:1},2],
  [4.4,{effR:.1},3]]},

'hip-side-leg-raise':{base:'sideL',yaw:15,pitch:20,side:true,
 pose:{hipL:[36,0,0],knL:66,hipR:[0,-2,0],knR:2,anR:[-10,0]},
 keys:[
  [0,{effR:.1},0],
  [1.2,{hipR:[0,18,0],effR:.6},1],
  [2.0,{hipR:[0,38,0],effR:1},2],
  [2.6,{hipR:[0,38,0],effR:1},2],
  [4.6,{effR:.1},3]]},

'hip-flexor-stretch':{base:'halfkneelR',yaw:-85,pitch:8,side:true,
 props:[['cushion',{at:[-.09,0,-.12]}]],
 keys:[
  [0,{effR:0},0],
  [1.2,{root:{y:-.40,pitch:-8},lum:[10,0,0],hipR:[-12,0,0],knR:94,effR:-.3},1],
  [2.8,{root:{y:-.415,z:.16,pitch:-6},lum:[8,0,0],hipR:[-26,0,0],knR:80,effR:-1},2],
  [4.8,{root:{y:-.415,z:.16,pitch:-6},lum:[8,0,0],hipR:[-26,0,0],knR:80,effR:-1},2],
  [6.6,{effR:0},3]]},

'hip-piriformis-stretch':{base:'crook',yaw:-40,pitch:28,side:true,
 pose:{foot:null,hip:[50,2,0],kn:102,an:[-24,0],
  hand:{p:[-.23,.04,.02],f:[0,0,1],n:[0,-1,0],pole:[-.4,.2,-.9]}},
 keys:[
  [0,{effR:0},0],
  [1.6,{hipR:[62,24,52],knR:102,anR:[5,0],effR:-.4},1],
  [3.4,{hipL:[108,4,0],knL:104,anL:[-25,0],hipR:[96,28,56],knR:106,anR:[5,0],lum:[8,0,0],
   handR:{p:[-.06,.24,-.04],f:[1,0,.2],n:[0,-.3,.95],pole:[-.6,-.2,-.4]},
   handL:{p:[.10,.24,-.04],f:[-1,0,.2],n:[0,-.3,.95],pole:[.6,-.2,-.4]},effR:-1},2],
  [5.4,{hipL:[108,4,0],knL:104,anL:[-25,0],hipR:[96,28,56],knR:106,anR:[5,0],lum:[8,0,0],
   handR:{p:[-.06,.24,-.04],f:[1,0,.2],n:[0,-.3,.95],pole:[-.6,-.2,-.4]},
   handL:{p:[.10,.24,-.04],f:[-1,0,.2],n:[0,-.3,.95],pole:[.6,-.2,-.4]},effR:-1},2],
  [7.2,{effR:0},3]]},

'lb-prone-extension':{base:'prone',yaw:90,pitch:10,
 pose:{hand:{p:[-.21,.02,.46],f:[0,0,1],n:[0,-1,0],pole:[-.4,.4,-.8]}},
 keys:[
  [0,{eff:.1},0],
  [1.8,{root:{pitch:86},lum:[-26,0,0],tho:[-18,0,0],cer:[-10,0,0],head:[-8,0,0],eff:.95},1],
  [2.8,{root:{pitch:86},lum:[-26,0,0],tho:[-18,0,0],cer:[-10,0,0],head:[-8,0,0],eff:.95},2],
  [4.8,{eff:.1},3]]},

'lb-hip-hinge':{base:'stand',yaw:95,pitch:8,
 props:[['wand',{hand:'R',len:1.05}]],
 pose:{foot:{x:.04},fin:.7,th:[.5,.4,0],
  handR:{p:[0,1.44,-.11],f:[1,0,0],n:[0,0,1],pole:[-.7,-.2,-.4]},
  handL:{p:[0,.98,-.13],f:[-.85,-.52,0],n:[0,0,-1],pole:[.7,-.2,-.4]}},
 keys:[
  [0,{root:{y:-.01},eff:.1},0],
  [1.8,{root:{y:-.10,z:-.18,pitch:52},
   handR:{p:[0,1.20,.19],f:[1,0,0],n:[0,-.788,.616],pole:[-.7,0,-.4]},
   handL:{p:[0,.95,-.14],f:[-.85,-.32,-.41],n:[0,.788,-.616],pole:[.7,0,-.4]},eff:1},1],
  [2.8,{root:{y:-.10,z:-.18,pitch:52},
   handR:{p:[0,1.20,.19],f:[1,0,0],n:[0,-.788,.616],pole:[-.7,0,-.4]},
   handL:{p:[0,.95,-.14],f:[-.85,-.32,-.41],n:[0,.788,-.616],pole:[.7,0,-.4]},eff:1},2],
  [4.6,{root:{y:-.01},eff:.2},3]]},

'lb-standing-extension':{base:'wide',yaw:95,pitch:8,
 pose:{root:{y:-.01},hand:{p:[-.10,.94,-.10],f:[.36,-.82,.44],n:[.56,.55,.62],pole:[-.6,-.2,-1]}},
 keys:[
  [0,{eff:.1},0],
  [1.6,{root:{y:-.01,z:.05,pitch:-8},lum:[-26,0,0],tho:[-12,0,0],cer:[6,0,0],
   hand:{p:[-.10,.92,-.04],f:[.36,-.82,.44],n:[.56,.55,.62],pole:[-.6,-.2,-1]},eff:1},1],
  [2.8,{root:{y:-.01,z:.05,pitch:-8},lum:[-26,0,0],tho:[-12,0,0],cer:[6,0,0],
   hand:{p:[-.10,.92,-.04],f:[.36,-.82,.44],n:[.56,.55,.62],pole:[-.6,-.2,-1]},eff:1},2],
  [4.4,{eff:.1},3]]},

'hip-single-leg-bridge':{base:'crook',yaw:-95,pitch:15,side:true,
 pose:{footL:null,hipL:[45,0,0],knL:4,anL:[-10,0]},
 keys:[
  [0,{effR:.1},0],
  [1.6,{root:{pitch:-114},tho:[16,0,0],cer:[12,0,0],hipL:[22,0,0],knL:4,anL:[-10,0],effR:1},1],
  [2.8,{root:{pitch:-114},tho:[16,0,0],cer:[12,0,0],hipL:[22,0,0],knL:4,anL:[-10,0],effR:1},2],
  [4.8,{effR:.1},3]]},

'hip-band-abduction-standing':{base:'stand',yaw:15,pitch:8,side:true,
 props:[['table',{at:[0,0,.41],h:.86,w:1.0,d:.40}],['band',{pts:['ankleR','ankleL'],col:'coral'}]],
 pose:{footR:null,hipR:[0,4,0],knR:2,anR:[0,0],footL:{x:.04},
  hand:{p:[-.19,.88,.27],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.8,-.3]}},
 keys:[
  [0,{effR:.1},0],
  [1.6,{hipR:[0,34,0],effR:1},1],
  [2.4,{hipR:[0,34,0],effR:1},2],
  [4.4,{effR:.1},3]]},

'hip-adductor-squeeze':{base:'crook',yaw:25,pitch:35,
 props:[['smallball',{r:.09,at:[0,.38,.36],col:'coral',name:'ball'}]],
 pose:{foot:null,hip:[52,6,0],kn:102,an:[-42,0]},
 keys:[
  [0,{obj:{ball:[0,.38,.36]},eff:.1},0],
  [1.4,{hip:[52,-1,0],obj:{ball:[0,.38,.36]},eff:1},1],
  [3.6,{hip:[52,-1,0],chest:.25,obj:{ball:[0,.38,.36]},eff:.9},2],
  [5.0,{obj:{ball:[0,.38,.36]},eff:.1},3]]},

'hip-band-walk':{base:'wide',yaw:15,pitch:8,flow:true,
 props:[['band',{pts:['thighR','thighL'],col:'coral'}]],
 pose:{sh:[60,25,0],el:70},
 keys:[
  [0,{root:{x:0,y:-.06,pitch:8},footR:{x:.12},footL:{x:.12},eff:.2},0],
  [.7,{root:{x:0,y:-.07,pitch:10},footR:{x:.14},footL:{x:.14},eff:.4},1],
  [1.4,{root:{x:-.06,y:-.07,pitch:10},footR:{x:.28,y:.07},footL:{x:.14},effR:.9},2],
  [2.1,{root:{x:-.14,y:-.07,pitch:10},footR:{x:.28},footL:{x:.14},eff:.8},2],
  [2.8,{root:{x:-.22,y:-.07,pitch:10},footR:{x:.34},footL:{x:-.08,y:.07},effL:.9},2],
  [3.5,{root:{x:-.22,y:-.07,pitch:10},footR:{x:.34},footL:{x:-.08},eff:.6},2],
  [4.2,{root:{x:-.14,y:-.07,pitch:10},footR:{x:.28},footL:{x:.14,y:.07},effL:.9},3],
  [4.9,{root:{x:-.06,y:-.07,pitch:10},footR:{x:.28},footL:{x:.14},eff:.8},3],
  [5.6,{root:{x:0,y:-.07,pitch:10},footR:{x:.14,y:.07},footL:{x:.14},effR:.9},3],
  [6.3,{root:{x:0,y:-.06,pitch:8},footR:{x:.12},footL:{x:.12},eff:.2},0]]},

'hip-march-seated':{base:'sit',yaw:48,pitch:12,alt:true,
 pose:{footR:null,hipR:[88,2,0],knR:88,anR:[-4,0]},
 keys:[
  [0,{effR:.1},0],
  [1.4,{hipR:[124,2,0],knR:106,anR:[-8,0],effR:1},1],
  [2.0,{hipR:[124,2,0],knR:106,anR:[-8,0],effR:1},1],
  [3.2,{hipR:[88,2,0],knR:88,anR:[-4,0],effR:.2},2],
  [3.6,{effR:.1},3]]},

'hip-quadruped-extension':{base:'quad',yaw:80,pitch:10,alt:true,
 keys:[
  [0,{effR:.1},0],
  [1.6,{hipR:[14,0,0],knR:90,anR:[-10,0],effR:1},1],
  [2.6,{hipR:[14,0,0],knR:90,anR:[-10,0],effR:1},2],
  [4.4,{effR:.1},3]]},

'lb-side-lying-rotation':{base:'crook',yaw:20,pitch:45,alt:true,
 pose:{foot:null,hip:[54,2,0],kn:104,an:[-24,0],sh:[18,98,0],el:15,pro:-75},
 keys:[
  [0,{eff:0},0],
  [1.8,{hipR:[78,24,-45],hipL:[78,-18,45],kn:100,an:[-25,0],lum:[0,0,-14],tho:[0,0,-20],effR:-1},1],
  [4.2,{hipR:[78,24,-45],hipL:[78,-18,45],kn:100,an:[-25,0],lum:[0,0,-14],tho:[0,0,-20],chest:.3,effR:-1},2],
  [6.0,{eff:0},3]]},

'lb-prone-leg-raise':{base:'prone',yaw:-95,pitch:12,alt:true,
 props:[['pillow',{at:[0,.04,.02],w:.45,h:.08,d:.28}]],
 keys:[
  [0,{effR:.1},0],
  [1.6,{hipR:[-16,3,0],knR:2,anR:[-30,0],effR:1},1],
  [2.4,{hipR:[-16,3,0],knR:2,anR:[-30,0],effR:1},2],
  [4.2,{effR:.1},3]]},

'hip-adductor-stretch':{base:'longsit',yaw:20,pitch:22,
 pose:{hip:[116,46,56],kn:114,an:[-10,18],lum:[16,0,0],
  hand:{p:[-.08,.09,.41],f:[0,-1,.3],n:[1,0,0],pole:[-.6,.4,0]}},
 keys:[
  [0,{eff:0},0],
  [1.6,{hip:[110,54,58],kn:112,an:[-10,20],lum:[18,0,0],
   hand:{p:[-.08,.08,.41],f:[0,-1,.3],n:[1,0,0],pole:[-.6,.2,0]},eff:-.6},1],
  [3.4,{hip:[108,58,58],kn:112,an:[-10,22],lum:[22,0,0],tho:[14,0,0],
   hand:{p:[-.08,.08,.41],f:[0,-1,.3],n:[1,0,0],pole:[-.5,-.2,.2]},eff:-1},2],
  [5.4,{hip:[108,58,58],kn:112,an:[-10,22],lum:[22,0,0],tho:[14,0,0],
   hand:{p:[-.08,.08,.41],f:[0,-1,.3],n:[1,0,0],pole:[-.5,-.2,.2]},eff:-1},2],
  [7.2,{eff:0},3]]},

'hip-lateral-step-up':{base:'stand',yaw:15,pitch:8,side:true,
 props:[['step',{at:[-.32,0,0],h:.15,ry:90}],['bars',{at:[0,0,.26],ry:90,h:1.02,w:.22,len:1.2}]],
 pose:{handR:{p:[-.20,1.03,.18],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.8,-.3]},shL:[0,12,0],elL:20},
 keys:[
  [0,{root:{x:0,y:0},footR:{x:.04},footL:{x:.04},effR:.1},0],
  [1.2,{root:{x:-.08,y:-.04,pitch:8},footR:{x:.24,y:.15},footL:{x:.04},
   handR:{p:[-.25,1.03,.18],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.8,-.3]},effR:.5},1],
  [2.4,{root:{x:-.32,y:.15},footR:{x:.38,y:.15},footL:{x:-.26,y:.15},
   handR:{p:[-.44,1.03,.18],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.8,-.3]},effR:1},2],
  [3.0,{root:{x:-.32,y:.15},footR:{x:.38,y:.15},footL:{x:-.26,y:.15},
   handR:{p:[-.44,1.03,.18],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.8,-.3]},effR:1},2],
  [4.4,{root:{x:-.12,y:-.04,pitch:8},footR:{x:.38,y:.15},footL:{x:.04},
   handR:{p:[-.28,1.03,.18],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.8,-.3]},effR:.6},3],
  [5.6,{root:{x:0,y:0},footR:{x:.04},footL:{x:.04},effR:.1},3]]},

'lb-sciatic-nerve-glide':{base:'sit',yaw:-85,pitch:8,side:true,
 pose:{footR:null,hipR:[90,2,0],knR:92,anR:[-6,0],lum:[18,0,0],tho:[14,0,0],
  hand:{p:[-.19,.46,-.12],f:[0,0,-1],n:[0,-1,0],pole:[-.4,-.3,-1]}},
 keys:[
  [0,{knR:92,anR:[-6,0],cer:[24,0,0],head:[10,0,0]},0],
  [2.0,{knR:6,anR:[16,0],cer:[-28,0,0],head:[-14,0,0]},1],
  [4.0,{knR:92,anR:[-6,0],cer:[24,0,0],head:[10,0,0]},2],
  [5.8,{knR:6,anR:[16,0],cer:[-28,0,0],head:[-14,0,0]},3],
  [7.6,{knR:92,anR:[-6,0],cer:[24,0,0],head:[10,0,0]},3]]},

'lb-supine-hamstring-stretch':{base:'crook',yaw:-95,pitch:12,side:true,
 props:[['strap',{pts:['handR','footR','handL'],col:'blue'}]],
 pose:{footL:{x:.02,z:.46},footR:null,hipR:[48,2,0],knR:100,anR:[-35,0],sh:[42,26,0],el:75,pro:40},
 keys:[
  [0,{effR:0},0],
  [1.2,{hipR:[72,2,0],knR:55,anR:[8,0],sh:[72,44,0],el:65,effR:-.4},1],
  [3.0,{hipR:[84,2,0],knR:6,anR:[16,0],sh:[82,58,0],el:55,effR:-1},2],
  [5.0,{hipR:[84,2,0],knR:6,anR:[16,0],sh:[82,58,0],el:55,effR:-1},2],
  [7.0,{effR:0},3]]},

'hip-bridge-march':{base:'crook',yaw:-75,pitch:18,
 pose:{foot:null,hip:[52,2,0],kn:102,an:[-42,0]},
 keys:[
  [0,{eff:.1},0],
  [1.4,{root:{pitch:-114},tho:[16,0,0],cer:[12,0,0],hip:[4,2,0],kn:84,an:[-22,0],eff:.8},0],
  [2.6,{root:{pitch:-114},tho:[16,0,0],cer:[12,0,0],hipR:[62,2,0],knR:90,anR:[-10,0],hipL:[4,2,0],knL:84,anL:[-22,0],effL:1,effR:.4},1],
  [3.8,{root:{pitch:-114},tho:[16,0,0],cer:[12,0,0],hip:[4,2,0],kn:84,an:[-22,0],eff:.8},2],
  [5.0,{root:{pitch:-114},tho:[16,0,0],cer:[12,0,0],hipL:[62,2,0],knL:90,anL:[-10,0],hipR:[4,2,0],knR:84,anR:[-22,0],effR:1,effL:.4},3],
  [6.2,{root:{pitch:-114},tho:[16,0,0],cer:[12,0,0],hip:[4,2,0],kn:84,an:[-22,0],eff:.8},3],
  [7.6,{eff:.1},3]]},

'hip-kneeling-flexor-stretch':{base:'halfkneelR',yaw:-85,pitch:8,side:true,
 props:[['cushion',{at:[-.09,0,-.12]}]],
 pose:{handL:{p:[.12,.54,.33],f:[0,0,1],n:[0,-1,0],pole:[.5,-.2,-.5]},handR:{p:[-.19,.80,-.01],f:[0,-.9,.4],n:[.9,.4,0],pole:[-.5,-.2,-.5]}},
 keys:[
  [0,{effR:0},0],
  [1.2,{root:{y:-.40,pitch:-8},lum:[10,0,0],hipR:[-12,0,0],knR:94,
   handL:{p:[.12,.54,.35],f:[0,0,1],n:[0,-1,0],pole:[.5,-.2,-.5]},
   handR:{p:[-.19,.80,.01],f:[0,-.9,.4],n:[.9,.4,0],pole:[-.5,-.2,-.5]},effR:-.3},1],
  [2.8,{root:{y:-.415,z:.16,pitch:-6},lum:[8,0,0],hipR:[-26,0,0],knR:80,
   handL:{p:[.12,.54,.40],f:[0,0,1],n:[0,-1,0],pole:[.5,-.2,-.5]},
   handR:{p:[-.19,.79,.15],f:[0,-.9,.4],n:[.9,.4,0],pole:[-.5,-.2,-.5]},effR:-1},2],
  [4.8,{root:{y:-.415,z:.16,pitch:-6},lum:[8,0,0],hipR:[-26,0,0],knR:80,
   handL:{p:[.12,.54,.40],f:[0,0,1],n:[0,-1,0],pole:[.5,-.2,-.5]},
   handR:{p:[-.19,.79,.15],f:[0,-.9,.4],n:[.9,.4,0],pole:[-.5,-.2,-.5]},effR:-1},2],
  [6.6,{effR:0},3]]},

'hip-seated-external-rotation':{base:'sit',yaw:15,pitch:15,side:true,
 props:[['band',{pts:['ankleR','ankleL'],col:'coral'}]],
 pose:{footR:null,hipR:[88,2,0],knR:88,anR:[-4,0],footL:{x:.07,z:.38}},
 keys:[
  [0,{effR:.1},0],
  [1.6,{hipR:[92,0,34],knR:90,anR:[-6,0],effR:1},1],
  [2.4,{hipR:[92,0,34],knR:90,anR:[-6,0],effR:1},2],
  [4.4,{effR:.1},3]]},

'hip-standing-extension-band':{base:'stand',yaw:-85,pitch:8,side:true,
 props:[['table',{at:[0,0,.41],h:.86,w:1.0,d:.40}],['anchorpost',{at:[-.10,0,.78]}],['band',{pts:[[-.10,.12,.78],'ankleR'],col:'coral'}]],
 pose:{footR:null,hipR:[0,2,0],knR:2,anR:[0,0],footL:{x:.04},
  hand:{p:[-.19,.88,.27],f:[0,0,1],n:[0,-1,0],pole:[-.5,-.8,-.3]}},
 keys:[
  [0,{effR:.1},0],
  [1.6,{hipR:[-24,2,0],knR:4,anR:[-8,0],effR:1},1],
  [2.4,{hipR:[-24,2,0],knR:4,anR:[-8,0],effR:1},2],
  [4.4,{effR:.1},3]]},

'ball-bridge':{base:'supine',yaw:-95,pitch:12,
 info:{name:'Exercise ball bridge',region:'lowBack',goal:'Strengthens the glutes and core while balancing the lower legs on an exercise ball.',steps:['Lie on your back with your calves resting on a large exercise ball.','Tighten your tummy and lift your hips into a bridge.','Hold steady at the top without letting the ball roll.','Lower your hips slowly back to the mat.'],cautions:'Keep your ribs down and do not arch your lower back.',sets:2,reps:10,holdSeconds:2,perDay:1,muscles:['m_gluteus_maximus_muscle','m_semitendinosus_muscle','m_transversus_abdominis_muscle'],equipment:['Exercise ball','Mat']},
 props:[['ball',{r:.30,at:[0,.30,.658],name:'ball'}]],
 keys:[
  [0,{hip:[58,4,0],kn:4,an:[-15,0],obj:{ball:[0,.30,.658]},eff:.1},0],
  [1.6,{root:{pitch:-110},tho:[14,0,0],cer:[10,0,0],hip:[19,4,0],kn:4,an:[-15,0],obj:{ball:[0,.30,.685]},eff:1},1],
  [2.8,{root:{pitch:-110},tho:[14,0,0],cer:[10,0,0],hip:[19,4,0],kn:4,an:[-15,0],obj:{ball:[0,.30,.685]},eff:1},2],
  [4.8,{hip:[58,4,0],kn:4,an:[-15,0],obj:{ball:[0,.30,.658]},eff:.1},3]]},

'ball-seated-pelvic-tilt':{base:'sit',yaw:95,pitch:8,noBase:true,surf:.56,
 info:{name:'Seated pelvic tilt on ball',region:'lowBack',goal:'Gently mobilises the lower back and pelvis while seated on an exercise ball.',steps:['Sit tall near the middle of a large exercise ball with feet flat.','Tuck your tailbone under to gently round your lower back and roll the ball forward slightly.','Then tilt your pelvis forward to arch your lower back gently.','Move slowly and smoothly between the two positions.'],cautions:'Keep the movement small and comfortable, with both feet steady on the floor.',sets:2,reps:12,holdSeconds:0,perDay:1,muscles:['m_transversus_abdominis_muscle','m_rectus_abdominis_muscle','m_iliocostalis_lumborum_muscle'],equipment:['Exercise ball']},
 props:[['ball',{r:.30,at:[0,.30,-.04],name:'ball'}]],
 pose:{foot:{x:.08,z:.42},sh:[55,20,0],el:65,pro:70},
 keys:[
  [0,{root:{y:-.28,z:-.02,pitch:0},lum:[0,0,0],obj:{ball:[0,.30,-.04]},eff:.1},0],
  [1.6,{root:{y:-.28,z:.03,pitch:-14},lum:[22,0,0],tho:[6,0,0],obj:{ball:[0,.30,.02]},eff:.85},1],
  [3.4,{root:{y:-.28,z:-.06,pitch:14},lum:[-20,0,0],tho:[-4,0,0],obj:{ball:[0,.30,-.08]},eff:.85},2],
  [5.0,{root:{y:-.28,z:-.02,pitch:0},lum:[0,0,0],obj:{ball:[0,.30,-.04]},eff:.1},3]]},

'ball-hamstring-curl':{base:'supine',yaw:-95,pitch:12,
 info:{name:'Exercise ball hamstring curl',region:'hip',goal:'Strengthens the hamstrings and glutes while keeping the hips lifted.',steps:['Lie on your back with your heels on top of a large exercise ball.','Lift your hips into a bridge so your body forms a straight line.','Bend your knees to roll the ball toward your hips.','Straighten your legs slowly to roll the ball back out, then lower.'],cautions:'Keep your hips lifted and level as the ball rolls.',sets:2,reps:10,holdSeconds:0,perDay:1,muscles:['m_semitendinosus_muscle','m_long_head_of_biceps_femoris','m_gluteus_maximus_muscle'],equipment:['Exercise ball','Mat']},
 props:[['ball',{r:.30,at:[0,.30,.749],name:'ball'}]],
 keys:[
  [0,{hip:[52,4,0],kn:4,an:[-10,0],obj:{ball:[0,.30,.749]},eff:.1},0],
  [1.4,{root:{pitch:-118},tho:[14,0,0],cer:[10,0,0],hip:[3,4,0],kn:4,an:[-10,0],obj:{ball:[0,.30,.775]},eff:.7},1],
  [3.0,{root:{pitch:-118},tho:[14,0,0],cer:[10,0,0],hip:[49,4,0],kn:88,an:[-20,0],obj:{ball:[0,.30,.50]},eff:1},2],
  [4.6,{root:{pitch:-118},tho:[14,0,0],cer:[10,0,0],hip:[3,4,0],kn:4,an:[-10,0],obj:{ball:[0,.30,.775]},eff:.7},3],
  [6.0,{hip:[52,4,0],kn:4,an:[-10,0],obj:{ball:[0,.30,.749]},eff:.1},3]]},

'ball-back-stretch':{base:'kneel',yaw:90,pitch:12,noBase:true,
 info:{name:'Exercise ball back stretch',region:'lowBack',goal:'Gently stretches the lower back and shoulders in a supported kneeling reach.',steps:['Kneel on a mat with your hands resting on top of a large exercise ball in front of you.','Push the ball forward as you sit your hips back toward your heels.','Let your chest and head drop between your arms for a gentle stretch.','Hold, then roll the ball back to return upright.'],cautions:'Keep the movement gentle and avoid forcing your shoulders.',sets:2,reps:6,holdSeconds:5,perDay:1,muscles:['m_latissimus_dorsi_muscle','m_iliocostalis_lumborum_muscle','m_multifidus_lumborum_muscle'],equipment:['Exercise ball','Mat']},
 props:[['mat',{at:[0,0,-.1]}],['ball',{r:.32,at:[0,.32,.46],name:'ball'}]],
 keys:[
  [0,{root:{pitch:0},kn:99,hip:[0,6,0],lum:[0,0,0],hand:{p:[-.16,.635,.42],f:[0,-.1,.99],n:[0,-.99,-.1],pole:[-.8,.1,-.2]},obj:{ball:[0,.32,.46]},eff:0},0],
  [1.8,{root:{pitch:66},kn:132,hip:[108,10,0],lum:[22,0,0],tho:[14,0,0],cer:[8,0,0],hand:{p:[-.16,.62,.72],f:[0,.05,.99],n:[0,-.99,.05],pole:[-.8,.1,-.2]},obj:{ball:[0,.32,.80]},eff:-.7},1],
  [3.6,{root:{pitch:68},kn:134,hip:[112,10,0],lum:[24,0,0],tho:[16,0,0],cer:[10,0,0],head:[6,0,0],hand:{p:[-.16,.62,.78],f:[0,.05,.99],n:[0,-.99,.05],pole:[-.8,.1,-.2]},obj:{ball:[0,.32,.86]},eff:-1},2],
  [5.4,{root:{pitch:68},kn:134,hip:[112,10,0],lum:[24,0,0],tho:[16,0,0],cer:[10,0,0],head:[6,0,0],hand:{p:[-.16,.62,.78],f:[0,.05,.99],n:[0,-.99,.05],pole:[-.8,.1,-.2]},obj:{ball:[0,.32,.86]},eff:-1},2],
  [7.2,{root:{pitch:0},kn:99,hip:[0,6,0],lum:[0,0,0],hand:{p:[-.16,.635,.42],f:[0,-.1,.99],n:[0,-.99,-.1],pole:[-.8,.1,-.2]},obj:{ball:[0,.32,.46]},eff:0},3]]}
};
