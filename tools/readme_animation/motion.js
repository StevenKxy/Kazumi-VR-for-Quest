
import * as T from './three.module.min.js'
const glb = new Uint8Array(await (await fetch('./meta-quest-touch-plus-right.glb')).arrayBuffer())
const len=new DataView(glb.buffer).getUint32(12,true)
const model=JSON.parse(new TextDecoder().decode(glb.slice(20,20+len)))
const texture=new Image()
texture.src = './controller-texture.png'
await texture.decode()
const tw=texture.width
const map=document.createElement('canvas')
map.width=map.height=tw
const ctx=map.getContext('2d')
ctx.drawImage(texture,0,0)
const tex=ctx.getImageData(0,0,tw,tw).data
function accessor(id){
  const a=model.accessors[id], v=model.bufferViews[a.bufferView]
  const Type = a.componentType===5126 ? Float32Array : Uint16Array
  return new Type(glb.buffer,glb.byteOffset+28+len+v.byteOffset+(a.byteOffset||0),a.count*({VEC3:3,VEC2:2,SCALAR:1}[a.type]))
}
const nodes = model.nodes.map(n=>{
  const obj = new T.Object3D()
  if(n.translation) obj.position.fromArray(n.translation)
  if(n.rotation) obj.quaternion.fromArray(n.rotation)
  if(n.scale) obj.scale.fromArray(n.scale)
  if(n.mesh!==undefined){
    const p=model.meshes[n.mesh].primitives[0]
    obj.geo = {pos:accessor(p.attributes.POSITION),norm:accessor(p.attributes.NORMAL),uv:accessor(p.attributes.TEXCOORD_0),ix:accessor(p.indices)}
  }
  return obj
})
model.nodes.forEach((n,i)=>n.children?.forEach(j=>nodes[i].add(nodes[j])))
const clamp = (x,l=0,h=1)=>Math.min(h,Math.max(x,l))
const mix=(a,b,t)=>a+(b-a)*t
const ease=t=>clamp(t)**2*(3-2*clamp(t))
const step=(t,a,b)=>ease((t-a)/(b-a))
const bump=(t,a,b,c,d)=>step(t,a,b)*(1-step(t,c,d))
const rad=a=>a*Math.PI/180
const W=640,H=480,S=2,w=W*S,h=H*S
function render({pitch=0,yaw=0,roll=0,x=320,y=240,scale=4,trigger=0,A=0,B=0,grip=0,click=0,horiz=0,vert=0,highlight={},debug=false}){
  for(const [n,min,max,val] of [[2,0,7,A],[4,6,5,B],[15,13,12,grip],[29,26,27,trigger],[25,16,17,click],[24,19,18,(1+horiz)/2],[23,21,20,(1+vert)/2]]){
    nodes[n].position.lerpVectors(nodes[min].position,nodes[max].position,val)
    nodes[n].quaternion.slerpQuaternions(nodes[min].quaternion,nodes[max].quaternion,val)
  }
  nodes[30].updateMatrixWorld(true)
  const cam = new T.Matrix4().makeRotationFromEuler(new T.Euler(rad(pitch),rad(yaw),rad(roll),'ZXY'))
  cam.multiply(new T.Matrix4().makeTranslation(0,0,.025))
  const depth = new Float32Array(w*h).fill(-Infinity)
  const id = new Uint8Array(w*h)
  const rgba = new Uint8ClampedArray(w*h*4)
  for(const [j,obj] of nodes.entries()){
    if(!obj.geo)continue
    const {pos,norm,uv,ix} = obj.geo
    const m=cam.clone().multiply(obj.matrixWorld), nm=new T.Matrix3().getNormalMatrix(m)
    const vertices=[]
    for(let i=0;i<pos.length/3;i++){
      const v=new T.Vector3().fromArray(pos,i*3).applyMatrix4(m).multiplyScalar(1000)
      const n=new T.Vector3().fromArray(norm,i*3).applyMatrix3(nm).normalize()
      vertices.push({x:(v.x*scale+x)*S,y:(y-v.y*scale)*S,z:v.z,nx:n.x,ny:n.y,nz:n.z,u:uv[i*2]*tw,v:uv[i*2+1]*tw})
    }
    for(let i=0;i<ix.length;i+=3){
      const a=vertices[ix[i]],b=vertices[ix[i+1]],c=vertices[ix[i+2]]
      const dx=b.x-a.x,dy=b.y-a.y,ex=c.x-a.x,ey=c.y-a.y
      const det=dx*ey-dy*ex
      if(det>=-1e-7)continue
      const l=Math.max(0,Math.ceil(Math.min(a.x,b.x,c.x))),r=Math.min(w-1,Math.max(a.x,b.x,c.x))
      const top=Math.max(0,Math.ceil(Math.min(a.y,b.y,c.y))),bottom=Math.min(h-1,Math.max(a.y,b.y,c.y))
      for(let row=top;row<=bottom;row++)for(let col=l;col<=r;col++){
        const f=((col-a.x)*ey-(row-a.y)*ex)/det,g=((row-a.y)*dx-(col-a.x)*dy)/det
        if(f<0 || g<0 || f+g>1)continue
        const q=1-f-g,z=a.z*q+b.z*f+c.z*g,idx=row*w+col
        if(depth[idx]>z)continue
        depth[idx]=z;id[idx]=j
        const nx=a.nx*q+b.nx*f+c.nx*g,ny=a.ny*q+b.ny*f+c.ny*g,nz=a.nz*q+b.nz*f+c.nz*g
        const u=a.u*q+b.u*f+c.u*g,v=a.v*q+b.v*f+c.v*g
        const color=tex[4*((v|0)*tw+(u|0))]
        const light=clamp(-.39*nx+.71*ny+.53*nz+.15)
        const shine=clamp(-.29*nx+.5*ny+.81*nz)**16
        const rim=(1-clamp(nz))**3
        const hi=highlight[j]||0
        let R,G,B
        if(j===8 && color>135){
          const sh=clamp(.13+.83*light+.13*shine+.15*rim)
          R=203+52*sh;G=216+39*sh;B=220+32*sh
        }else{
          const sh=light*25+10*rim+22*shine+(j===8?-4:0)
          R=69+sh;G=82+sh;B=91+sh
          if(color>85 && j!==14 && j!==28){
            R=G=B=240
          } else if(hi){
            R=mix(R,0+light*24,hi);G=mix(G,111+light*88,hi);B=mix(B,101+light*72,hi)
          } else if(color>135){
            R+=127;G+=125;B+=123
          }
        }
        const p=idx*4
        rgba[p]=R;rgba[p+1]=G;rgba[p+2]=B;rgba[p+3]=255
      }
    }
  }
  const bounds={}
  for(let k=0;k<id.length;k++){
    const j=id[k]
    if(!j)continue
    const b=bounds[j]??=[W,H,0,0]
    const X=k%w/S,Y=Math.floor(k/w)/S
    b[0]=Math.min(b[0],X);b[1]=Math.min(b[1],Y);b[2]=Math.max(b[2],X);b[3]=Math.max(b[3],Y)
    let occ=0
    for(let offset of [-6,6,-6*w,6*w,-13,-13*w,13,13*w]){
      if(depth[k+offset]>depth[k]+2.2)occ+=.042
    }
    if(occ)for(let channel=0;channel<3;channel++)rgba[k*4+channel]*=1-occ
  }
  if(debug)console.log({pitch,yaw,bounds})
  return {rgba,id,bounds,camera:cam}
}

const canvas=document.querySelector('canvas')
const screenContext=canvas.getContext('2d',{willReadFrequently:true})
const big=document.createElement('canvas')
const layer=document.createElement('canvas')
big.width=layer.width=w
big.height=layer.height=h
const c=big.getContext('2d')
c.scale(S,S)
const ink='#283b4a',mint='#006b5f',primary='#006b5f'
const tau=Math.PI*2
function fill(color){
  c.fillStyle=color
  c.fill()
}
function stroke(color,width){
  c.lineWidth=width
  c.lineJoin=c.lineCap='round'
  c.strokeStyle=color
  c.stroke()
}
function line(points,close=false){
  c.beginPath()
  for(const p of points)c.lineTo(...p)
  if(close)c.closePath()
}
function disk(x,y,r,color){
  c.beginPath()
  c.arc(x,y,r,0,tau)
  if(color)fill(color)
}
function opacity(alpha,fn){
  if(alpha<=0)return
  c.save()
  c.globalAlpha*=alpha
  fn()
  c.restore()
}
function ripple(x,y,start,progress,color=mint){
  if(progress<0||progress>=1)return
  const growth=1-(1-progress)**2
  opacity((1-progress)**.82,()=>{
    disk(x,y,start+65*growth,color+'29')
    stroke(color,6-3*growth)
  })
}
function arrow(x,y,angle,length=27,color=mint){
  c.save()
  c.translate(x,y)
  c.rotate(angle)
  line([[-length,0],[0,0]])
  stroke(color,7)
  line([[-13,-13],[0,0],[-13,13]])
  stroke(color,7)
  c.restore()
}
function device(opts){
  const {rgba,bounds,id,camera}=render(opts)
  layer.getContext('2d').putImageData(new ImageData(rgba,w,h),0,0)
  c.drawImage(layer,0,0,W,H)
  function center(key){
    const [l,t,r,b]=bounds[key]
    return [(l+r)/2,(t+b)/2]
  }
  return {center,bounds,id,camera}
}
function controls(n,t){
  const act=bump(t,.16,.25,.47,.63)
  const wave=(t-.19)/.55
  if(n===1){
    const cut=[[375,0],[266,480]]
    c.save()
    line([[0,0],...cut,[0,H]],true)
    c.clip()
    c.fillStyle='#c4efdd'
    c.fillRect(0,0,W,H)
    const {id,bounds}=device({yaw:90,roll:-50,scale:8.3,x:323,y:144,trigger:act,highlight:{28:.55+.45*act}})
    const [l,top,r,bottom]=bounds[28]
    const contour=[]
    for(let y=top+13;y<=bottom-6;y+=2){
      const pos=id.indexOf(28,y*S*w)
      if(pos<0 || pos>=(y*S+1)*w)continue
      contour.push([pos%w/S-7-45*(1-(1-clamp(wave))**2),y])
    }
    opacity(bump(wave,0,.08,.18,1),()=>{
      line(contour)
      stroke(primary,6)
    })
    c.restore()
    c.save()
    line([...cut,[W,H],[W,0]],true)
    c.clip()
    const a=device({pitch:112,roll:-6,x:462,y:138,scale:10.8,A:act,highlight:{1:.52+.48*act}})
    ripple(...a.center(1),54,wave)
    c.restore()
    line(cut)
    stroke('#f4fff8',7)
    return
  }
  if(n===2||n===3){
    const double=n===2
    const key=double?22:3
    const press=double?bump(t,.13,.19,.21,.29)+bump(t,.31,.37,.39,.47):act
    const pose=double?{pitch:95,roll:-5,x:212,y:323,scale:10.7}:{pitch:109,roll:-6,x:460,y:275,scale:10.8}
    const body=device({...pose,click:double?press:0,B:double?0:press,highlight:{[key]:.42+.58*press}})
    const [x,y]=body.center(key)
    if(double){
      ripple(x,y-6,76,(t-.15)/.53)
      ripple(x,y-6,76,(t-.33)/.53)
    }else ripple(x,y,60,wave)
    return
  }
  const grip=bump(t,.06,.155,.84,.94)
  const move=bump(t,.23,.37,.43,.57)-bump(t,.57,.69,.74,.84)
  if(n===4){
    const roll=-26*move
    const pose={pitch:36,yaw:12,roll:roll-8,x:320,y:215,scale:5.2}
    const body=device({...pose,grip,highlight:{14:.45+.55*grip}})
    ripple(...body.center(14),31,(t-.09)/.29,ink)
    c.save()
    c.translate(320,289)
    c.rotate(-rad(roll*.72))
    const begin=rad(-151),end=rad(-29),r=233
    c.beginPath()
    c.arc(0,0,r,begin,end)
    stroke(primary,8)
    for(const a of [begin,end])arrow(r*Math.cos(a),r*Math.sin(a),a+Math.sign(a+Math.PI/2)*Math.PI/2,0,primary)
    c.restore()
    return
  }
  const vertical=n===5
  const body=device({pitch:79,yaw:38,roll:-31,x:314,y:186,scale:5.7,grip,vert:vertical?-move:0,horiz:vertical?0:move,highlight:{14:.42+.58*grip,22:.14+.84*Math.abs(move)}})
  ripple(...body.center(14),33,(t-.09)/.3,ink)
  const [x,y]=body.center(22)
  const stickTransform=body.camera.clone().multiply(nodes[22].matrixWorld)
  const axisIndex=vertical?1:0
  const axis=new T.Vector3().setFromMatrixColumn(stickTransform,axisIndex)
  const axisLength=Math.hypot(axis.x,axis.y)
  const direction={x:axis.x/axisLength,y:-axis.y/axisLength}
  opacity(grip,()=>{
    for(const sign of [-1,1]){
      const travel=92+18*Math.max(sign*move,0)
      opacity(.58+.42*Math.max(0,sign*move),()=>{
        const ax=x+direction.x*travel*sign
        const ay=y+direction.y*travel*sign
        const angle=Math.atan2(direction.y*sign,direction.x*sign)
        c.save()
        c.translate(ax,ay)
        c.rotate(angle)
        c.beginPath()
        c.roundRect(-43,-22,58,44,22)
        fill('#163b38')
        arrow(0,0,0,28,'#8cf3d0')
        c.restore()
      })
    }
  })
}

function windows(n,t){
  const resizing=n===7
  const yaw=n===8
  const grab=bump(t,.19,.235,.705,.75)
  const show=bump(t,.105,.17,.745,.84)
  const drag=bump(t,.235,.39,.44,.60)-.8*bump(t,.44,.63,.83,1)
  const angle=rad((yaw?34:37)*drag)
  const dx=101*step(t,.24,.41)-77*step(t,.44,.62)+49*step(t,.62,.71)
  const dy=27*step(t,.24,.41)-93*step(t,.42,.63)+21*step(t,.63,.71)
  const commit=bump(t,.725,.738,.86,1)
  const wide=resizing?374+dx*commit:426
  const high=resizing?215-dy*commit:244
  const x0=resizing?92:107,y0=resizing?360-high:118
  function project(x,y){
    if(resizing)return [x+x0,y+y0]
    let a=x-wide/2,b=y-high/2
    const z=(yaw?a:b)*Math.sin(angle)
    if(yaw)a*=Math.cos(angle)
    else b*=Math.cos(angle)
    return [320+a*740/(740-z),240+b*740/(740-z)]
  }
  function rounded(x,y,width,height,r){
    const pts=[]
    for(const [i,[cx,cy]] of [[width-r,r],[width-r,height-r],[r,height-r],[r,r]].entries()){
      for(let j=0;j<=12;j++){
        const a=(i-1+j/12)*Math.PI/2
        pts.push(project(x+cx+r*Math.cos(a),y+cy+r*Math.sin(a)))
      }
    }
    line(pts,true)
  }
  function shape(fn,color,count=100){
    line(Array.from({length:count},(_,i)=>project(...fn(i/count*tau))),true)
    fill(color)
  }
  function oval(x,y,r,color){
    shape(a=>[x+r*Math.cos(a),y+r*Math.sin(a)],color)
  }
  c.save()
  rounded(0,0,wide,high,22)
  c.shadowColor='#1646383a'
  c.shadowBlur=36
  c.shadowOffsetY=22
  fill('#164f48')
  c.restore()
  c.save()
  c.clip()
  fill('#0f514b')
  oval(wide*.81,high*.27,68,'#257566')
  oval(wide*.81,high*.27,44,'#ffdf93')
  for(const [x,y,r] of [[.16,.26,16],[.57,.23,8],[.26,.15,6],[.92,.47,10]]){
    shape(a=>[wide*x+r*Math.cos(a)**3,high*y+r*Math.sin(a)**3],'#cbf9cf',36)
  }
  function hills(x,y,rx,ry,color){
    shape(a=>[x*wide+rx*wide*Math.cos(a),y*high+ry*high*Math.sin(a)],color)
  }
  hills(.42,1.05,.55,.65,'#6ed4ae')
  hills(1.05,1.13,.59,.62,'#bcf1b6')
  hills(-.09,1.1,.61,.53,'#2e947c')
  hills(.76,1.38,.66,.6,'#0c6658')
  c.restore()
  const dragging=bump(t,.215,.245,.708,.737)
  const cornerX=466+dx,cornerY=145+dy
  if(resizing)opacity(dragging,()=>{
    rounded(0,cornerY-y0,cornerX-92,360-cornerY,21)
    stroke('#1239319c',9)
    stroke('#fff',5)
  })
  const centerPoint=project(wide/2,high/2)
  const place=resizing?[cornerX+10,cornerY-10]:yaw?project(wide+17,high/2):project(wide/2,-17)
  opacity(show,()=>{
    if(resizing){
      c.beginPath()
      c.moveTo(place[0]-34,place[1])
      c.arcTo(place[0],place[1],place[0],place[1]+34,24)
      c.lineTo(place[0],place[1]+34)
    }else{
      const pts=[-34,34].map(d=>yaw?project(wide+17,high/2+d):project(wide/2+d,-17))
      line(pts)
    }
    stroke('#14352d',13)
    stroke('white',8)
  })
  if(!resizing && yaw && Math.abs(angle)>.012)opacity(show*.9,()=>{
    const [cx,cy]=centerPoint
    disk(cx,cy,8,'#ffffff')
    disk(cx,cy,4,'#006b5f')
    c.beginPath()
    c.arc(cx,cy,15,0,tau)
    stroke('#006b5f',2)
  })
  const approach=bump(t,0,.17,.76,.935)
  const start=yaw?[411,306]:resizing?[328,242]:[259,213]
  const tip=place.map((v,i)=>mix(start[i],v+(resizing?(i===0?-7:7):0),approach))
  ripple(...tip,10,(t-.206)/.18,mint)
  disk(...tip,16-7*grab,grab>.65?'#76ffd0':'#fff')
  stroke('#103c34',3)
}
const titles=['扳机或 A 键','双击摇杆回正','B 键返回','握住侧键旋转','推远与拉近','等比缩放','自由调整宽高','左右转向','调整俯仰']
const lengths=[44,38,40,68,68,68,78,78,78]
const picker=document.getElementById('scene')
titles.forEach((title,i)=>picker.add(new Option(title,i+1)))
function draw(n,t){
  c.fillStyle='#f1f6f5'
  c.fillRect(0,0,W,H)
  c.fillStyle='#e2f3ef'
  c.fillRect(0,0,7,H)
  c.fillStyle='#ffffff'
  c.beginPath()
  c.roundRect(16,16,W-32,H-32,24)
  c.shadowColor='#153f3920'
  c.shadowBlur=18
  c.shadowOffsetY=6
  c.fill()
  c.shadowColor='transparent'
  if(n<7)controls(n,t)
  else windows(n,t)
  screenContext.drawImage(big,0,0,W,H)
}
window.draw=draw
window.lengths=lengths
let start=performance.now()
picker.onchange=()=>{start=performance.now()}
document.querySelector('#last').onclick=()=>{picker.selectedIndex=(picker.selectedIndex+8)%9;picker.onchange()}
document.querySelector('#next').onclick=()=>{picker.selectedIndex=(picker.selectedIndex+1)%9;picker.onchange()}
function tick(now){
  const n=+picker.value
  draw(n,((now-start)/(lengths[n-1]*50))%1)
  requestAnimationFrame(tick)
}
if(!location.search)requestAnimationFrame(tick)
