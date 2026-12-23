/* The layers picture beside a treatment. Drag it anywhere; pushed off the edge, or closed with its
   button, it is gone, and the Layers button brings it back where it started. */
const $=s=>document.querySelector(s),B=document.body;
export function sliceBox({open,redraw,reframe}){
 const box=$('#sl'),L=$('#layB');
 const show=v=>{B.toggleAttribute('data-layers',v);B.removeAttribute('data-moved');box.style.transform='';if(v)redraw();reframe()};
 let d=null,x=0,y=0;
 box.addEventListener('pointerdown',e=>{if(e.target.closest('button'))return;e.stopPropagation();const r=box.getBoundingClientRect(),m=B.hasAttribute('data-moved');if(!m)x=y=0;d={px:e.clientX,py:e.clientY,x,y,r,go:m};box.setPointerCapture(e.pointerId)});
 box.addEventListener('pointermove',e=>{if(!d)return;const dx=e.clientX-d.px,dy=e.clientY-d.py;if(!d.go&&Math.hypot(dx,dy)<6)return;if(!d.go)B.setAttribute('data-moved','');d.go=d.hot=true;x=d.x+dx;y=d.y+dy;box.style.transform=`translate(${x}px,${y}px)`});
 const drop=()=>{if(!d)return;const hot=d.hot;d=null;if(!hot)return;const r=box.getBoundingClientRect(),w=innerWidth,h=innerHeight,cx=r.left+r.width/2,cy=r.top+r.height/2;
  // mostly outside: put away. A little outside: back in, so its button stays in reach.
  if(cx<r.width*.2||cy<r.height*.2||cx>w-r.width*.2||cy>h-r.height*.2)return show(false);
  x+=Math.max(0,6-r.left)-Math.max(0,r.right-w+6);y+=Math.max(0,6-r.top)-Math.max(0,r.bottom-h+6);box.style.transform=`translate(${x}px,${y}px)`;reframe()};
 box.addEventListener('pointerup',drop);box.addEventListener('pointercancel',drop);
 $('#slX').onclick=()=>show(false);L.onclick=()=>show(true);B.toggleAttribute('data-layers',open);
}
