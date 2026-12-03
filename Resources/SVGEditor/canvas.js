const $ = id => document.getElementById(id);
const frame = $("figure"), surface = $("surface"), ns = "http://www.w3.org/2000/svg";
const post = data => window.webkit.messageHandlers.svgEditor.postMessage(data);
const tags = "g,rect,circle,ellipse,line,path,polyline,polygon,text,image,use,switch,foreignObject";
const resources = "defs,clipPath,mask,marker,pattern,symbol,filter";
const shapeNames = {g:"组合",rect:"矩形",ellipse:"椭圆",circle:"圆",path:"路径",line:"线段",polygon:"多边形",polyline:"折线",text:"文字",image:"图片",use:"符号",switch:"标签",foreignObject:"富文本"};
let model, art, baseBox, camera, source = "", version = 0, raw = false;
let selected = [], tool = "select", snapping = true, showLayers = false;
let preview = new WeakMap(), original = new WeakMap(), drag = null, inlineText = null, space = false;
const past = [], future = [];
const round = n => Number(n.toFixed(5));
const point = (x,y) => new DOMPoint(x,y);
const translate = (x,y) => new DOMMatrix().translate(x,y);
function setAttrs(node, attrs) { for (const [k,v] of Object.entries(attrs)) node.setAttribute(k,v); return node; }
function shape(tag, attrs = {}) { return setAttrs(model.createElementNS(ns,tag),attrs); }
function bounds(n) { return preview.get(n).getBoundingClientRect(); }
function union(rects) {
    if (!rects.length) return null;
    const l=Math.min(...rects.map(r=>r.left)), t=Math.min(...rects.map(r=>r.top));
    return new DOMRect(l,t,Math.max(...rects.map(r=>r.right))-l,Math.max(...rects.map(r=>r.bottom))-t);
}
function rectStyle(el,r) { Object.assign(el.style,{left:r.x+"px",top:r.y+"px",width:r.width+"px",height:r.height+"px"}); }
function rectBetween(a,b) { return new DOMRect(Math.min(a.x,b.x),Math.min(a.y,b.y),Math.abs(b.x-a.x),Math.abs(b.y-a.y)); }
function screenPoint(e) { const r=frame.getBoundingClientRect(); return point(e.clientX-r.x,e.clientY-r.y); }
function inRoot(p) { return p.matrixTransform(art.getScreenCTM().inverse()); }
function boxCenter(r) { return point(r.x+r.width/2,r.y+r.height/2); }
function locked(n) { return !!n?.closest('[data-desk-locked="1"]'); }
function outermost(nodes) {
    const set=new Set(nodes);
    return [...set].filter(n=>{ for(let p=n.parentElement;p;p=p.parentElement) if(set.has(p)) return false; return true; });
}
function objects() {
    return [...model.documentElement.querySelectorAll(tags)].filter(n=>n.namespaceURI===ns &&
        !n.closest(resources) && !n.parentElement.closest("switch,foreignObject"));
}
function selectableHit(hit,drill){
    if(!hit || !art.contains(hit))return null;
    const sw=hit.closest("switch,foreignObject");
    let n=original.get(sw?.closest("switch") || sw || hit.closest(tags));
    if(!n || n===model.documentElement || locked(n) || n.closest(resources))return null;
    if(!drill){
        for(let parent=n;parent && parent!==model.documentElement;parent=parent.parentElement){
            if(parent.getAttribute("data-desk-group")==="1")n=parent;
        }
    }
    return n;
}
function hitStack(p,drill=false){
    const hits=frame.contentDocument.elementsFromPoint(p.x,p.y);
    return [...new Set(hits.map(hit=>selectableHit(hit,drill)).filter(Boolean))];
}
function hitAt(p,drill=false){
    const hit=frame.contentDocument.elementFromPoint(p.x,p.y);
    if(!hit || !art.contains(hit))return null;
    const first=selectableHit(hit,drill);
    if(first)return first;
    if(hit!==art){
        const below=hitStack(p,drill)[0];if(below)return below;
    }
    return nearLine(p);
}
// At fit zoom a connector can be thinner than one screen pixel.
function nearLine(p){
    for(const v of [...art.querySelectorAll("line,polyline,path[data-desk-connector]")].reverse()){
        if(v.closest(resources) || locked(original.get(v)))continue;
        const r=v.getBoundingClientRect(),tolerance=5;
        if(p.x<r.x-tolerance || p.x>r.right+tolerance || p.y<r.y-tolerance || p.y>r.bottom+tolerance)continue;
        const m=v.getScreenCTM();if(!m)continue;
        let points;
        if(v.localName==="line")points=ends(v);
        else if(v.localName==="polyline")points=Array.from(v.points,q=>point(q.x,q.y));
        else{const length=v.getTotalLength();points=Array.from({length:25},(_,i)=>v.getPointAtLength(length*i/24));}
        points=points.map(q=>q.matrixTransform(m));
        for(let i=1;i<points.length;i++){
            const a=points[i-1],b=points[i],dx=b.x-a.x,dy=b.y-a.y;
            const t=Math.min(1,Math.max(0,((p.x-a.x)*dx+(p.y-a.y)*dy)/(dx*dx+dy*dy || 1)));
            if(Math.hypot(p.x-a.x-t*dx,p.y-a.y-t*dy)<=tolerance)return original.get(v);
        }
    }
    return null;
}
function choose(nodes) {
    selected=outermost(nodes.filter(n=>n?.isConnected && !locked(n)));
    syncUI();
}
function caption(n) {
    return n.getAttribute("data-desk-name") || n.getAttribute("aria-label") || n.querySelector(":scope > title")?.textContent ||
        (n.localName==="text" && n.textContent.trim().slice(0,36)) || n.id || shapeNames[n.localName] || n.localName;
}
function remember(stack,value) {
    stack.push(value);
    let bytes=0;
    for(let i=stack.length-1;i>=0;i--){
        bytes+=stack[i].length;
        if(i<stack.length-1 && (bytes>16000000 || stack.length-i>55)){stack.splice(0,i+1);break;}
    }
}
function send(value) {
    source=value;
    if ($("xml").value!==value) $("xml").value=value;
    post({kind:"edit",version,source:value});
}
function serialize() {
    let value=new XMLSerializer().serializeToString(model);
    const header=source.match(/^(?:\uFEFF)?<\?xml\s[^?]*\?>[ \t]*(?:\r?\n)?/);
    if(header && !value.startsWith("<?xml")) value=header[0]+value;
    if(source.endsWith("\n") && !value.endsWith("\n")) value+=source.endsWith("\r\n")?"\r\n":"\n";
    return value;
}
function commit() {
    portIndex=null;
    const value=serialize();
    if(value!==source){remember(past,source);future.length=0;send(value);}
    syncUI();
}
function history(from,to) {
    if(!from.length) return;
    remember(to,source);send(from.pop());loadModel(false);
}
function viewCamera() {
    portIndex=null;
    if(!art || !camera) return;
    art.setAttribute("viewBox",[camera.x,camera.y,camera.width,camera.height].join(" "));
    $("fit").textContent=Math.round(100*baseBox.width/camera.width)+"%";
    overlay();
}
function zoom(factor, anchor) {
    if(!art) return;
    const p=anchor?inRoot(anchor):boxCenter(camera);
    const z=Math.max(.12,Math.min(12,baseBox.width/camera.width*factor));
    const scale=baseBox.width/z/camera.width;
    camera=new DOMRect(p.x+(camera.x-p.x)*scale,p.y+(camera.y-p.y)*scale,camera.width*scale,camera.height*scale);
    viewCamera();
}
function loadModel(resetCamera) {
    dismissMenu();
    inlineText=null;inlineHistory=false;inlineBaseline=null;$("inline").hidden=true;drag=null;selected=[];
    if($("geometry").open) $("geometry").close();
    model=new DOMParser().parseFromString(source,"image/svg+xml");
    if(resetCamera) camera=null;
    paint();
}
function paint() {
    const doc=frame.contentDocument;
    if(!doc?.body || !model) return;
    art=null; preview=new WeakMap();original=new WeakMap();
    const root=model.documentElement;
    const valid=root.namespaceURI===ns && root.localName==="svg" && !model.getElementsByTagName("parsererror").length;
    $("sheet").hidden=!valid;$("notice").hidden=valid;
    $("notice").textContent=valid?"":"无法解析 SVG，请切换到源码检查 XML。";
    doc.body.replaceChildren();
    if(!valid){syncUI();return;}
    art=doc.importNode(root,true);
    doc.body.append(art);
    // Stable model nodes keep the selection across preview redraws. Never write viewport or handles into the file.
    const src=model.createTreeWalker(root,NodeFilter.SHOW_ELEMENT), copy=doc.createTreeWalker(art,NodeFilter.SHOW_ELEMENT);
    do {preview.set(src.currentNode,copy.currentNode);original.set(copy.currentNode,src.currentNode);} while(src.nextNode() && copy.nextNode());
    // Some diagram exporters put an XHTML label and a bitmap fallback in one switch.
    // WebKit can render the label directly inside our script-free preview.
    for(const label of art.querySelectorAll("switch > foreignObject"))
        if(label.getAttribute("requiredFeatures")==="http://www.w3.org/TR/SVG11/feature#Extensibility")label.removeAttribute("requiredFeatures");
    const b=art.viewBox.baseVal;
    baseBox=b.width>0 && b.height>0?new DOMRect(b.x,b.y,b.width,b.height):
        new DOMRect(0,0,art.width.baseVal.value || 300,art.height.baseVal.value || 150);
    camera ??= baseBox;
    art.style.setProperty("width","100%","important");art.style.setProperty("height","100%","important");art.style.display="block";
    selected=selected.filter(n=>preview.has(n) && !locked(n));
    viewCamera();syncUI();
}
function editDone() { paint(); updateConnections(true); commit(); }
function matrix(m) { return new DOMMatrix([m.a,m.b,m.c,m.d,m.e,m.f]); }
function transformState(n) {
    const v=preview.get(n); if(!v)return null;
    const parent=v.parentElement.getScreenCTM(), screen=v.getScreenCTM();
    if(!parent || !screen || Math.abs(parent.a*parent.d-parent.b*parent.c)<1e-10) return null;
    return {n,v,parent,inverse:matrix(parent).inverse(),screen:matrix(screen)};
}
const frameShapes = "rect,ellipse,circle,path,polygon";
function frameMembers(group) {
    if (!group?.matches('g[data-desk-group="1"]')) return null;
    const members = [...group.children].filter(n => n.matches(tags));
    return members[0]?.matches(frameShapes) && members.slice(1).some(n => n.matches("text") || n.querySelector("text")) ? members : null;
}
function resizeStates(nodes) {
    return nodes.flatMap(n => {
        const members = frameMembers(n);
        if (!members || n.getAttribute("data-desk-resize") !== "frame") return [transformState(n)].filter(Boolean);
        const states = members.map(transformState);
        if (states.some(s => !s)) return [transformState(n)].filter(Boolean);
        const outer = bounds(members[0]), inner = union(members.slice(1).map(bounds));
        // Use the existing balance of left/right and top/bottom margins. All content
        // shares one anchor so icons keep their original spacing from their labels.
        function anchor(start, length, contentStart, contentLength) {
            const space = length - contentLength;
            const fraction = space > 0.01 ? Math.max(0, Math.min(1, (contentStart - start) / space)) : 0.5;
            return start + fraction * length;
        }
        const pivot = point(anchor(outer.x,outer.width,inner.x,inner.width), anchor(outer.y,outer.height,inner.y,inner.height));
        for (const s of states.slice(1)) s.contentAnchor = pivot;
        return states;
    });
}
function transform(s, delta, write) {
    if (s.contentAnchor) {
        const target = s.contentAnchor.matrixTransform(delta);
        delta = translate(target.x - s.contentAnchor.x, target.y - s.contentAnchor.y);
    }
    const m=s.inverse.multiply(delta).multiply(s.screen);
    const values=[m.a,m.b,m.c,m.d,m.e,m.f];
    if(!values.every(Number.isFinite)) return;
    const attr="matrix("+values.map(round).join(" ")+")";
    s.v.setAttribute("transform",attr);
    if(write) s.n.setAttribute("transform",attr);
}
function overlay() {
    const nodes=selected.filter(n=>preview.has(n));
    const rect=art && union(nodes.map(bounds)), border=$("selection");
    border.hidden=!rect;
    $("members").replaceChildren();
    endpointHandles();
    if(!rect) return;
    rectStyle(border,rect);
    if(nodes.length>1) for(const n of nodes){
        const el=document.createElement("div");el.className="member";rectStyle(el,bounds(n));$("members").append(el);
    }
}
function syncUI() {
    overlay();
    $("status").textContent=tool!=="select"?toolLabels[tool] + " · 拖动绘制":selected.length===1?caption(selected[0]):selected.length+" 个对象已选";
    $("undo").disabled=!past.length;$("redo").disabled=!future.length;

    if(showLayers) listLayers();
    else if(!$("panel").hidden) syncProperties();
}
