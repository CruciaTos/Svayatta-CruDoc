/* Starting positions. ground:'auto' lowers or lifts the body so it rests on surface height `surf` (metres). */
export const BASES={
 stand:{pose:{foot:{}}},
 wide:{pose:{foot:{x:.1,yaw:6}}},
 sit:{ground:'auto',on:'seat',surf:.44,pose:{root:{y:-.40,z:-.02},foot:{x:.03,z:.38},sh:[60,22,0],el:55,pro:70},props:[['chair',{at:[0,0,-.05]}]]},
 plinthsit:{ground:'auto',on:'seat',surf:.55,pose:{root:{y:-.30},hip:[86,2,0],kn:86,an:[-8,0],sh:[60,16,0],el:50,pro:70},props:[['plinth',{at:[0,0,-.36],ry:90,h:.55,len:1.6}]]},
 supine:{ground:'auto',on:'trunk',pose:{root:{pitch:-90},hip:[0,4,4],an:[-22,0],sh:[0,14,0],el:12,pro:40},props:[['mat',{at:[0,0,-.02]}]]},
 crook:{ground:'auto',on:'trunk',pose:{root:{pitch:-90},foot:{x:.02,z:.50},sh:[0,16,0],el:12,pro:60},props:[['mat',{at:[0,0,-.02]}]]},
 prone:{ground:'auto',on:'trunk',pose:{root:{pitch:90},hip:[0,3,0],an:[-52,0],sh:[14,75,85],el:92,pro:70,cer:[0,0,0],head:[-6,0,0]},props:[['mat',{at:[0,0,0]}]]},
 sideR:{ground:'auto',on:'trunk',pose:{root:{roll:90},hip:[35,0,0],kn:60,shR:[102,82,0],elR:95,shL:[70,25,0],elL:35,cer:[0,-14,0],head:[0,-6,0]},props:[['mat',{at:[0,0,.05],ry:90}]]},
 sideL:{ground:'auto',on:'trunk',pose:{root:{roll:-90},hip:[35,0,0],kn:60,shL:[102,82,0],elL:95,shR:[70,25,0],elR:35,cer:[0,14,0],head:[0,6,0]},props:[['mat',{at:[0,0,.05],ry:90}]]},
 longsit:{ground:'auto',on:'seat',pose:{hip:[92,4,2],kn:2,an:[-6,0],sh:[90,-22,0],el:8,pro:70},props:[['mat',{at:[0,0,.35]}]]},
 quad:{pose:{root:{y:-.425,z:-.28,pitch:86},hip:[86,0,0],kn:99,an:[-58,0],toe:-15,hand:{p:[-.17,0,.27],f:[-.1,0,1],n:[0,-1,0],pole:[-.6,0,-1]},cer:[-14,0,0],head:[-8,0,0]},props:[['mat',{at:[0,0,-.15]}]]},
 kneel:{ground:'auto',on:'all',pose:{kn:99,an:[-58,0],toe:-15,sh:[0,8,0]},props:[['mat',{at:[0,0,-.1]}]]},
 halfkneelR:{pose:{root:{y:-.40},hipR:[-4,0,0],knR:94,anR:[-58,0],toeR:-15,footL:{x:.02,z:.44}},props:[['mat',{at:[0,0,.1]}]]},
 plank:{pose:{root:{y:-.44,z:-.1,pitch:76},foot:{z:-.94,heel:66},hand:{p:[-.19,0,.52],f:[0,0,1],n:[0,-1,0],pole:[-.5,.1,-1]},cer:[-8,0,0]},props:[['mat',{at:[0,0,-.1]}]]},
 elbowplank:{pose:{root:{y:-.62,z:-.1,pitch:84},foot:{z:-.99,heel:72},hand:{p:[-.17,.035,.75],f:[0,0,1],n:[0,-1,0],pole:[-.1,-1,-.6]},cer:[-6,0,0]},props:[['mat',{at:[0,0,-.1]}]]}
};
