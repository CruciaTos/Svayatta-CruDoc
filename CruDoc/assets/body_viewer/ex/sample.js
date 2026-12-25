/* Six worked examples of the format described in POSE.md */
export default {
'knee-bodyweight-squat':{base:'stand',yaw:55,
 pose:{foot:{x:.05,yaw:8},sh:[90,10,0],el:5},
 keys:[[0,{eff:.1},0],[1.8,{root:{y:-.36,z:-.24,pitch:30},tho:[-8,0,0],cer:[-10,0,0],sh:[90,78,0],eff:1},1],[2.4,{root:{y:-.36,z:-.24,pitch:30},tho:[-8,0,0],cer:[-10,0,0],sh:[90,78,0],eff:1},2],[4,{eff:.1},3]]},
'elbow-bicep-curl':{base:'stand',yaw:40,frame:'hum|ulna|rad|hand|chest|head|pelvis|fem',props:[['dumbbell',{hand:'R',kg:1.5}],['dumbbell',{hand:'L',kg:1.5}]],
 pose:{sh:[0,7,0],pro:-75,fin:.75,th:[.6,.5,0]},
 keys:[[0,{el:10,eff:.1},0],[1.6,{el:135,eff:1},1],[2,{el:135,eff:1},1],[4.2,{el:10,eff:.15},2]]},
'lb-bridge':{base:'crook',yaw:100,pitch:8,
 keys:[[0,{eff:.05},0],[1.6,{root:{pitch:-114},tho:[16,0,0],cer:[12,0,0],eff:1},1],[3.2,{root:{pitch:-114},tho:[16,0,0],cer:[12,0,0],eff:1},2],[5,{eff:.05},3]]},
'shoulder-finger-ladder':{base:'stand',yaw:-125,pitch:6,side:true,props:[['wall',{at:[0,0,.485]}],['fingerladder',{at:[-.2,0,.47]}]],
 info:{name:'Finger ladder climb',region:'shoulder',goal:'Raises the arm a little higher each time, with the fingers doing the climbing.',steps:['Stand facing the ladder, an arm’s length away.','Walk your first two fingers up, one rung at a time.','Stop at the highest rung you can reach without shrugging, and hold.','Walk your fingers back down slowly.'],cautions:'Stop at the first pinch at the top of the shoulder.',sets:2,reps:8,holdSeconds:5,perDay:2,muscles:['m_supraspinatus_muscle','m_serratus_anterior_muscle'],equipment:['Finger ladder']},
 pose:{prR:70,shL:[0,6,0]},
 keys:[[0,{handR:{p:[-.2,1.054,.435],f:[0,.8,.6],n:[0,-.6,.8],tip:2,pole:[-.5,-1,-.2]},finR:[.35,.15,.4,.45],effR:.2},0],...[1.206,1.358,1.51,1.662,1.814,1.928].flatMap((y,i)=>[[.4+i*.7,{handR:{p:[-.2,y-.03,.40],f:[0,.85,.53],n:[0,-.53,.85],tip:2,pole:[-.5,-1,-.2]},finR:[.1,.4,.4,.45],effR:.3+i*.12},1],[.7+i*.7,{handR:{p:[-.2,y,.435],f:[0,.85,.53],n:[0,-.53,.85],tip:2,pole:[-.5,-1,-.2]},finR:[.35,.15,.4,.45],effR:.35+i*.12},1]]),[6,{handR:{p:[-.2,1.928,.435],f:[0,.85,.53],n:[0,-.53,.85],tip:2,pole:[-.5,-1,-.2]},finR:[.35,.15,.4,.45],effR:1},2],[9,{handR:{p:[-.2,1.054,.435],f:[0,.8,.6],n:[0,-.6,.8],tip:2,pole:[-.5,-1,-.2]},finR:[.35,.15,.4,.45],effR:.2},3]]},
'core-bird-dog':{base:'quad',yaw:75,pitch:8,alt:true,
 keys:[[0,{eff:.2},0],[.7,{root:{x:.015},handR:{p:[-.18,.10,.34],f:[-.05,-.2,1],n:[0,-1,-.2],pole:[-.6,0,-1]},hipL:[52,0,0],knL:62,anL:[-40,0],eff:.6},1],[2.2,{root:{x:.02},handR:null,shR:[80,168,0],elR:4,proR:10,hipL:[-6,0,0],knL:4,anL:[-20,0],eff:1},1],[4.2,{root:{x:.02},handR:null,shR:[80,168,0],elR:4,proR:10,hipL:[-6,0,0],knL:4,anL:[-20,0],eff:1},2],[5.7,{root:{x:.015},handR:{p:[-.18,.10,.34],f:[-.05,-.2,1],n:[0,-1,-.2],pole:[-.6,0,-1]},hipL:[52,0,0],knL:62,anL:[-40,0],eff:.6},3],[6.6,{eff:.2},3]]},
'neck-side-stretch':{base:'sit',yaw:12,pitch:3,side:true,frame:'head|C\\d|hum|chest',
 keys:[[0,{},0],[1.8,{cer:[0,-34,0],head:[0,-6,0],effL:-1},1],[5,{cer:[0,-34,0],head:[0,-6,0],effL:-1},2],[6.6,{},3]]}
};
