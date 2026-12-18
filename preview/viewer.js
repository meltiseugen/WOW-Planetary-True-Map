const $ = id => document.getElementById(id);
const canvas = document.querySelector("canvas");
const message = $("message");
const clamp = (n, low, high) => Math.min(high, Math.max(low, n));
const focus = $("focus");
const places = {
  "World": [.5,.5], "Eastern Kingdoms": [.87,.51], "Kul Tiras": [.715,.49],
  "Broken Isles": [.585,.415], "Northrend": [.493,.155], "Pandaria": [.49,.81],
  "Khaz Algar": [.286,.84], "Kalimdor": [.17,.54], "Dragon Isles": [.767,.205],
  "Zandalar": [.55,.64], "The Maelstrom": [.46,.47], "Western ocean": [1.05555,.5]
};
for (const name in places) focus.add(new Option(name,name));
focus.add(new Option("Custom view","Custom view"));
focus.lastChild.disabled = true;

function shader(gl, type, src) {
  const part = gl.createShader(type);
  gl.shaderSource(part,src);
  gl.compileShader(part);
  if (!gl.getShaderParameter(part,gl.COMPILE_STATUS)) throw Error(gl.getShaderInfoLog(part));
  return part;
}

async function makeRenderer() {
  const gl = canvas.getContext("webgl2",{alpha:true,antialias:true,premultipliedAlpha:true});
  if (!gl) throw Error("WebGL 2 is unavailable. Open this page in Chrome or Edge with graphics acceleration enabled.");
  const program = gl.createProgram();
  gl.attachShader(program,shader(gl,gl.VERTEX_SHADER,`#version 300 es
    layout(location=0) in vec2 pos;
    layout(location=1) in vec2 uv;
    layout(location=2) in vec3 style;
    uniform vec2 size;
    uniform float scale;
    out vec2 tex;
    out vec3 paint;
    void main() {
      gl_Position=vec4((pos/size*2.-1.)*vec2(scale,-scale),0.,1.);
      tex=uv; paint=style;
    }`));
  gl.attachShader(program,shader(gl,gl.FRAGMENT_SHADER,`#version 300 es
    precision highp float;
    in vec2 tex;
    in vec3 paint;
    uniform sampler2D atlas;
    uniform sampler2D paper;
    out vec4 color;
    void main() {
      vec3 rgb=paint.z>.5 ? texture(paper,tex).rgb : texture(atlas,tex).rgb;
      color=vec4(rgb*paint.x*paint.y,paint.y);
    }`));
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program,gl.LINK_STATUS)) throw Error(gl.getProgramInfoLog(program));
  gl.useProgram(program);
  const bytes = 7*4;
  gl.bindBuffer(gl.ARRAY_BUFFER,gl.createBuffer());
  for (const [index,count,offset] of [[0,2,0],[1,2,8],[2,3,16]]) {
    gl.enableVertexAttribArray(index);
    gl.vertexAttribPointer(index,count,gl.FLOAT,false,bytes,offset);
  }
  const [atlas,blp] = await Promise.all([
    fetch("/atlas.jpg").then(r=>r.blob()).then(blob=>createImageBitmap(blob)),
    fetch("/paper.blp").then(r=>r.arrayBuffer())
  ]);
  function bind(unit,name,wrap) {
    gl.activeTexture(gl.TEXTURE0+unit);
    gl.bindTexture(gl.TEXTURE_2D,gl.createTexture());
    gl.uniform1i(gl.getUniformLocation(program,name),unit);
    gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_WRAP_S,wrap);
    gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_WRAP_T,wrap);
    gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MIN_FILTER,gl.LINEAR_MIPMAP_LINEAR);
    gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MAG_FILTER,gl.LINEAR);
  }
  bind(0,"atlas",gl.CLAMP_TO_EDGE);
  gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA,gl.RGBA,gl.UNSIGNED_BYTE,atlas);
  gl.generateMipmap(gl.TEXTURE_2D);
  atlas.close();
  bind(1,"paper",gl.REPEAT);
  // Read the addon's original BC3 BLP mip chain directly.
  const s3tc = gl.getExtension("WEBGL_compressed_texture_s3tc");
  if (!s3tc) throw Error("This browser cannot read BC3 textures. Try the integrated browser or Chrome.");
  const header = new DataView(blp);
  const word = i => header.getUint32(i,true);
  for (let level=0; word(20+level*4); level++) {
    const data = new Uint8Array(blp,word(20+level*4),word(84+level*4));
    gl.compressedTexImage2D(gl.TEXTURE_2D,level,s3tc.COMPRESSED_RGBA_S3TC_DXT5_EXT,
        Math.max(1,word(12)>>level),Math.max(1,word(16)>>level),0,data);
  }
  gl.enable(gl.BLEND);
  gl.blendFunc(gl.ONE,gl.ONE_MINUS_SRC_ALPHA);
  const size = gl.getUniformLocation(program,"size"), scale = gl.getUniformLocation(program,"scale");
  return (data,w,h,magnification) => {
    const ratio = Math.min(2,window.devicePixelRatio || 1);
    const cw = Math.round(w*ratio), ch = Math.round(h*ratio);
    if (canvas.width!==cw || canvas.height!==ch) { canvas.width=cw; canvas.height=ch; }
    gl.viewport(0,0,cw,ch);
    gl.clear(gl.COLOR_BUFFER_BIT);
    gl.uniform2f(size,w,h);
    gl.uniform1f(scale,magnification);
    gl.bufferData(gl.ARRAY_BUFFER,data,gl.STREAM_DRAW);
    gl.drawArrays(gl.TRIANGLES,0,data.byteLength/bytes);
  };
}

let draw, busy=false, dirty=false, epoch=0, dx=0, dy=0, anchor=null;
let flat=false, magnify=1, view=[.5,.5,1], target=1, savedGlobe;
function restore() {
  const params = new URLSearchParams(location.search);
  if (params.has("view")) {
    const [x,y,z,m,mode] = params.get("view").split(",").map(Number);
    if (x>=-0.056 && x<=1.056 && y>=0 && y<=1 && z>=1 && z<=6 && m>=1 && m<=4 && (mode===0 || mode===1)) {
      view=[x,y,z]; target=z; magnify=m; flat=Boolean(mode);
      focus.value="Custom view";
      return refresh();
    }
  }
  const region = params.get("focus");
  if (Object.hasOwn(places,region)) return selectPlace(region);
  try {
    const saved=JSON.parse(sessionStorage.getItem("azeroth"));
    if (saved) {
      view=saved.view; flat=saved.flat; magnify=saved.magnify; focus.value=saved.name;
      savedGlobe=saved.savedGlobe; target=view[2];
    }
  } catch {}
  refresh();
}
function selectPlace(name) {
  epoch++; dx=dy=0; anchor=null;
  flat=false; magnify=1; target=1;
  focus.value=name; view=[...places[name],1]; refresh();
}
function mode(next) {
  if (flat===next) return;
  epoch++; dx=dy=0; anchor=null;
  if (next) {
    savedGlobe={view,magnify,name:focus.value};
    view=[.5,.5,1]; magnify=1; focus.value="World";
  } else {
    view=savedGlobe?.view || [.5,.5,1]; magnify=savedGlobe?.magnify || 1;
    focus.value=savedGlobe?.name || "World";
  }
  flat=next; target=view[2]; refresh();
}
function refresh() {
  dirty=true;
  if (draw && !busy) requestAnimationFrame(render);
}
async function render() {
  if (!dirty || busy) return;
  const w=canvas.clientWidth,h=canvas.clientHeight;
  if (!w || !h) return;
  dirty=false; busy=true;
  const revision=epoch;
  const request=[w,h,...view,dx,dy,target,...(anchor || [w/2,h/2]),Number(flat)];
  dx=dy=0; anchor=null;
  try {
    const response=await fetch("/frame",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify(request)});
    if (!response.ok) throw Error(await response.text());
    const data=await response.arrayBuffer();
    if (epoch!==revision) return;
    const [x,y,z,limited]=JSON.parse(response.headers.get("X-View"));
    view=[x,y,z];
    draw(data,w,h,magnify);
    $("warning").textContent=limited?"Map rendering limit reached":"";
    message.textContent="";
    $("scale").textContent=Math.round(magnify*z*100)+"%";
    $("atlas").setAttribute("aria-pressed",flat);
    $("globe").setAttribute("aria-pressed",!flat);
    document.querySelector(".hint").textContent=flat?"Drag to pan  ·  Scroll to zoom":"Drag to rotate  ·  Scroll to zoom  ·  Shift + scroll to unfold";
    try {sessionStorage.setItem("azeroth",JSON.stringify({view,flat,magnify,name:focus.value,savedGlobe}));} catch {}
  } catch(err) {
    message.textContent=err.message;
  } finally {busy=false;if(dirty) refresh();}
}
function pan(x,y) {
  dx+=x/magnify; dy+=y/magnify;
  focus.value="Custom view";refresh();
}
function zoom(factor,unfold=false,point=null) {
  if (flat || unfold || target>1) {
    magnify=1; target=clamp(target*factor,1,6); anchor=point;
  } else magnify=clamp(magnify*factor,1,4);
  refresh();
}
let drag;
canvas.onpointerdown=e=>{
  if (e.button!==0) return;
  canvas.setPointerCapture(e.pointerId);
  drag=[e.clientX,e.clientY];
};
canvas.onpointermove=e=>{
  if (!drag || !canvas.hasPointerCapture(e.pointerId)) return;
  pan(e.clientX-drag[0],e.clientY-drag[1]);
  drag=[e.clientX,e.clientY];
};
canvas.onlostpointercapture=()=>{drag=null;};
canvas.onwheel=e=>{
  e.preventDefault();
  const amount=(e.deltaY||e.deltaX)*(e.deltaMode?24:1);
  zoom(Math.exp(-clamp(amount,-120,120)*0.002),e.shiftKey,[e.offsetX,e.offsetY]);
};
focus.onchange=()=>selectPlace(focus.value);
$("atlas").onclick=()=>mode(true);
$("globe").onclick=()=>mode(false);
$("in").onclick=()=>zoom(1.2);
$("out").onclick=()=>zoom(1/1.2);
$("scale").onclick=()=>{target=magnify=1;refresh();};
$("reset").onclick=()=>selectPlace("World");
let noticeTimer;
$("copy").onclick=async()=>{
  const values=[...view,magnify,Number(flat)].map(n=>Number(n.toFixed(7)));
  const url=location.origin+"/?view="+values.join(",");
  try {
    await navigator.clipboard.writeText(url);
    $("notice").textContent="View link copied";
    clearTimeout(noticeTimer);
    noticeTimer=setTimeout(()=>{$("notice").textContent="";},1800);
  } catch {
    window.prompt("Copy this local view link",url);
  }
};
$("full").onclick=()=>document.fullscreenElement?document.exitFullscreen():document.documentElement.requestFullscreen();
window.onkeydown=e=>{
  if (e.target===focus || e.altKey || e.ctrlKey || e.metaKey) return;
  const action={a:()=>mode(true),g:()=>mode(false),r:$("reset").onclick,f:$("full").onclick,
    "+":$("in").onclick,"=":$("in").onclick,"-":$("out").onclick,
    arrowleft:()=>pan(36,0),arrowright:()=>pan(-36,0),arrowup:()=>pan(0,36),arrowdown:()=>pan(0,-36)}[e.key.toLowerCase()];
  if(action) {e.preventDefault();action();}
};
try {
  draw=await makeRenderer();
  restore();
  new ResizeObserver(refresh).observe(canvas);
  const changes=new EventSource("/updates");
  changes.onopen=()=>{$("state").className="live";$("state").textContent="Live";refresh();};
  changes.onmessage=e=>e.data==="html"?location.reload():refresh();
  changes.onerror=()=>{$("state").className="";$("state").textContent="Reconnecting";};
} catch(err) {message.textContent=err.message;}
