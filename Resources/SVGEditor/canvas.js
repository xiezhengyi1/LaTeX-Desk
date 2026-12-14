const $ = id => document.getElementById(id);
const frame = $("figure"), surface = $("surface"), ns = "http://www.w3.org/2000/svg";
const post = data => window.webkit.messageHandlers.svgEditor.postMessage(data);
const tags = "g,rect,circle,ellipse,line,path,polyline,polygon,text,image,use,switch,foreignObject";
const resources = "defs,clipPath,mask,marker,pattern,symbol,filter";
const shapeNames = {g:"组合",rect:"矩形",ellipse:"椭圆",circle:"圆",path:"路径",line:"线段",polygon:"多边形",polyline:"折线",text:"文字",image:"图片",use:"符号",switch:"标签",foreignObject:"富文本"};
let model, art, baseBox, camera, source = "", version = 0, raw = false, suspended = false;
let selected = [], tool = "select", snapping = true, showLayers = false;
let preview = new WeakMap(), original = new WeakMap(), drag = null, space = false;
const past = [], future = [];
const round = n => Number(n.toFixed(5));
const point = (x,y) => new DOMPoint(x,y);
const translate = (x,y) => new DOMMatrix().translate(x,y);
function setChangedAttribute(node,name,value) {
    const text=String(value);
    if(node.getAttribute(name)!==text)node.setAttribute(name,text);
}
function setAttrs(node, attrs) { for (const [k,v] of Object.entries(attrs)) setChangedAttribute(node,k,v); return node; }
function shape(tag, attrs = {}) { return setAttrs(model.createElementNS(ns,tag),attrs); }
function bounds(n) { return preview.get(n).getBoundingClientRect(); }
function union(rects) {
    if (!rects.length) return null;
    let {left,top,right,bottom}=rects[0];
    for(const r of rects){
        left=Math.min(left,r.left);top=Math.min(top,r.top);
        right=Math.max(right,r.right);bottom=Math.max(bottom,r.bottom);
    }
    return new DOMRect(left,top,right-left,bottom-top);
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
        !n.hasAttribute("data-desk-text-background") && !n.closest(resources) && !n.parentElement.closest("switch,foreignObject"));
}
function selectionUnit(n,drill=false) {
    n = n?.closest(textBoxSelector) || n;
    if(!drill)for(let p=n?.parentElement;p && p!==model.documentElement;p=p.parentElement){
        if(p.getAttribute("data-desk-group")==="1")n=p;
    }
    return n;
}
function displayedInCanvas(view,cache){
    if(!view || view===art)return true;
    if(cache?.has(view))return cache.get(view);
    const shown=frame.contentWindow.getComputedStyle(view).display!=="none" && displayedInCanvas(view.parentElement,cache);
    cache?.set(view,shown);
    return shown;
}
function visibleOnCanvas(n,cache){
    const view=preview.get(n);
    return !!view?.getClientRects().length && displayedInCanvas(view,cache) &&
        frame.contentWindow.getComputedStyle(view).visibility==="visible";
}
function selectionUnits(){
    // The canvas treats an explicit group as one object. Imported SVG wrappers remain
    // individually selectable in the Objects panel.
    const display=new Map();
    return [...new Set(objects().filter(n=>!locked(n) &&
        (n.localName!=="g" || n.getAttribute("data-desk-group")==="1"))
        .map(n=>selectionUnit(n)))].filter(n=>visibleOnCanvas(n,display));
}
function selectableHit(hit,drill){
    if(!hit || !art.contains(hit))return null;
    const sw=hit.closest("switch,foreignObject");
    const n=original.get(sw?.closest("switch") || sw || hit.closest(tags));
    if(!n || n===model.documentElement || locked(n) || n.closest(resources))return null;
    return selectionUnit(n,drill);
}
function hitStack(p,drill=false){
    const hits=frame.contentDocument.elementsFromPoint(p.x,p.y);
    return [...new Set(hits.map(hit=>selectableHit(hit,drill)).filter(Boolean))];
}
function hitAt(p,drill=false,lineFallback=true){
    const hit=frame.contentDocument.elementFromPoint(p.x,p.y);
    if(!hit || !art.contains(hit))return null;
    const first=selectableHit(hit,drill);
    if(first)return first;
    if(hit!==art){
        const below=hitStack(p,drill)[0];if(below)return below;
    }
    return lineFallback?selectionUnit(nearLine(p),drill):null;
}
// At fit zoom a connector can be thinner than one screen pixel.
function nearLine(p){
    for(const v of [...art.querySelectorAll(lineCandidates)].reverse()){
        const n=original.get(v);
        if(n && !v.closest(resources) && !locked(n) && isLine(n) && nearLineStroke(v,p,5) && visibleOnCanvas(n))return n;
    }
    return null;
}
function nearLineStroke(v,p,tolerance){
    const r=v.getBoundingClientRect();
    if(p.x<r.left-tolerance || p.x>r.right+tolerance || p.y<r.top-tolerance || p.y>r.bottom+tolerance)return false;
    const m=v.getScreenCTM();if(!m)return false;
    let points;
    if(v.localName==="line")points=ends(v);
    else if(v.localName==="polyline")points=Array.from(v.points,q=>point(q.x,q.y));
    else{
        const length=v.getTotalLength();
        const segments=Math.max(24,Math.min(128,Math.ceil(Math.max(r.width,r.height)/12)));
        points=Array.from({length:segments+1},(_,i)=>v.getPointAtLength(length*i/segments));
    }
    points=points.map(q=>q.matrixTransform(m));
    return points.some((b,i)=>{
        if(!i)return false;
        const a=points[i-1],dx=b.x-a.x,dy=b.y-a.y;
        const t=Math.min(1,Math.max(0,((p.x-a.x)*dx+(p.y-a.y)*dy)/(dx*dx+dy*dy || 1)));
        return Math.hypot(p.x-a.x-t*dx,p.y-a.y-t*dy)<=tolerance;
    });
}
function guardedHit(p,event){
    const hit=hitAt(p,drillsIntoGroup(event));
    if(selected.includes(hit) || event.metaKey || event.shiftKey)return hit;
    const tolerance=6;
    for(const n of selected){
        const view=preview.get(n);
        if(!view || !visibleOnCanvas(n))continue;
        if(isLine(n)){
            if(nearLineStroke(view,p,tolerance))return n;
            continue;
        }
        const r=view.getBoundingClientRect();
        if(p.x<r.left-tolerance || p.x>r.right+tolerance || p.y<r.top-tolerance || p.y>r.bottom+tolerance)continue;
        if([p.x-r.left,r.right-p.x,p.y-r.top,r.bottom-p.y].some(d=>Math.abs(d)<=tolerance))return n;
    }
    return hit;
}
function choose(nodes) {
    selected=outermost(nodes.filter(n=>n?.isConnected && !locked(n)));
    syncUI();
}
function drillsIntoGroup(event){return event.metaKey && event.altKey;}
function extendsSelection(event){return event.shiftKey || (event.metaKey && !event.altKey);}
function pick(n,extend=false){
    if(!extend){choose([n]);return;}
    // A group and its children cannot be transformed together. Prefer the object just clicked.
    const others=selected.filter(o=>!n.contains(o) && !o.contains(n));
    choose(selected.includes(n)?others:[...others,n]);
}
function caption(n) {
    const label = n.matches("text") ? n : n.querySelector(":scope > text");
    const id = /^desk-(?:[a-f0-9]{1,8}-){3}[a-f0-9]{1,8}$/i.test(n.id) ? "" : n.id;
    return n.getAttribute("data-desk-name") || n.getAttribute("aria-label") || n.querySelector(":scope > title")?.textContent ||
        label?.textContent.trim().slice(0,36) || id || shapeNames[n.localName] || n.localName;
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
    if (raw && $("xml").value!==value) $("xml").value=value;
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
function viewCamera(updateOverlay=true) {
    portIndex=null;
    if(!art || !camera) return;
    art.setAttribute("viewBox",[camera.x,camera.y,camera.width,camera.height].join(" "));
    $("fit").textContent=Math.round(100*baseBox.width/camera.width)+"%";
    if(updateOverlay)overlay();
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
    cancelDiagramGesture();
    if(resetCamera)$("growCanvas").hidden=true;
    dismissMenu();
    cancelPointerFrame();
    hideDragFeedback();
    showSite(null);$("wire").setAttribute("hidden","");$("marquee").hidden=true;
    resetLabelEditor();drag=null;selected=[];
    if($("geometry").open) $("geometry").close();
    if($("stencilDialog").open) $("stencilDialog").close();
    const oldViewBox=model?.documentElement.getAttribute("viewBox");
    model=new DOMParser().parseFromString(source,"image/svg+xml");
    if(resetCamera || oldViewBox!==model.documentElement.getAttribute("viewBox"))camera=null;
    paint();
}
function paint(refreshUI=true) {
    if(suspended)return;
    const doc=frame.contentDocument;
    if(!doc?.body || !model) return;
    art=null; preview=new WeakMap();original=new WeakMap();
    connectionIndex=null;layerTree=null;
    const root=model.documentElement;
    const valid=root.namespaceURI===ns && root.localName==="svg" && !model.getElementsByTagName("parsererror").length;
    $("sheet").hidden=!valid;$("notice").hidden=valid;
    $("notice").textContent=valid?"":"无法解析 SVG，请切换到源码检查 XML。";
    doc.body.replaceChildren();
    if(!valid){if(refreshUI)syncUI();return;}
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
    viewCamera(false);
    if(refreshUI){
        syncArrowShafts(false);
        const {labels}=connectionIndex ??= indexConnections();
        for(const [wire,items] of labels)if(!wire.hasAttribute(wireMaskKey))syncWireLabelMask(wire,items,false);
        syncUI();
    }
}
function editDone() {
    paint(false);
    for (const text of model.querySelectorAll(textBoxSelector + " > text")) syncLabelBackground(text);
    updateConnections(true);
    commit();
}
function matrix(m) { return new DOMMatrix([m.a,m.b,m.c,m.d,m.e,m.f]); }
function transformState(n) {
    const v=preview.get(n); if(!v)return null;
    const parent=v.parentElement.getScreenCTM(), screen=v.getScreenCTM();
    if(!parent || !screen || Math.abs(parent.a*parent.d-parent.b*parent.c)<1e-10) return null;
    return {n,v,parent,inverse:matrix(parent).inverse(),screen:matrix(screen)};
}
const frameShapes = "rect,ellipse,circle,path,polygon";
function frameMembers(group) {
    if (!group?.matches('g[data-desk-group="1"]') || group.matches(textBoxSelector)) return null;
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
function lineSelectionOutline(node){
    const view=preview.get(node),m=view.getScreenCTM();
    if(!m)return null;
    const d=view.localName==="path"?view.getAttribute("d"):view.localName==="polyline"?
        Array.from(view.points,(p,i)=>(i?"L":"M")+p.x+" "+p.y).join(""):
        ends(view).map((p,i)=>(i?"L":"M")+p.x+" "+p.y).join("");
    const style=frame.contentWindow.getComputedStyle(view);
    const scale=style.vectorEffect==="non-scaling-stroke"?1:Math.max(Math.hypot(m.a,m.b),Math.hypot(m.c,m.d));
    const width=style.stroke==="none"?0:(parseFloat(style.strokeWidth) || 0)*scale;
    const outline=document.createElementNS(ns,"path");
    return setAttrs(outline,{d,transform:matrix(m).toString(),"stroke-width":Math.max(7,width+5),
        "vector-effect":"non-scaling-stroke"});
}
function selectionObstacles(nodes,affected){
    const picked=new Set(nodes),display=new Map(),items=[];
    function isPicked(n){
        for(let p=n;p;p=p.parentElement)if(picked.has(p))return true;
        return false;
    }
    for(const n of objects()){
        // A wrapper's empty space is not artwork. Its visible children count individually.
        if(n.localName==="g")continue;
        const labelFor=n.getAttribute("data-desk-label-for");
        const wire=labelFor && model.getElementById(labelFor);
        if(isPicked(n) || isPicked(wire) || !visibleOnCanvas(n,display))continue;
        const moving=affected?.has(n) || affected?.has(wire);
        items.push({n,rect:moving?null:bounds(n)});
    }
    return items;
}
function selectionFrameIsClear(rect,nodes){
    // Static neighbours only need to be measured once per drag. Attached lines and
    // their labels still need fresh bounds when a selected object moves.
    const moving=drag?.moved && (drag.mode==="move" || drag.mode==="handle");
    const items=moving?(drag.selectionObstacles ??= selectionObstacles(nodes,drag.affected)):selectionObstacles(nodes);
    return !items.some(({n,rect:fixed})=>{
        const other=fixed || bounds(n);
        return other.left<rect.right && other.right>rect.left && other.top<rect.bottom && other.bottom>rect.top;
    });
}
function overlay() {
    const nodes=art?selected.filter(n=>preview.has(n)):[];
    const lines=nodes.filter(isLine),rects=nodes.filter(n=>!isLine(n)).map(bounds);
    const multiple=nodes.length>1;
    const rect=union(multiple?[...rects,...lines.map(bounds)]:rects);
    const border=$("selection"),members=$("members"),strokes=$("lineOutlines");
    let outline=null;
    if(rect && !labelEdit){
        const width=Math.max(8,rect.width),height=Math.max(8,rect.height);
        const frame=new DOMRect(rect.x-(width-rect.width)/2,rect.y-(height-rect.height)/2,width,height);
        if(!multiple || selectionFrameIsClear(frame,nodes))outline=frame;
    }
    const separate=!labelEdit && !outline && (multiple || lines.length>0);
    members.toggleAttribute("hidden",!separate);
    setChangedAttribute($("memberOutlines"),"d",separate?rects.map(r=>`M${r.x} ${r.y}h${r.width}v${r.height}h${-r.width}Z`).join(""):"");
    strokes.replaceChildren(...(separate?lines.map(lineSelectionOutline).filter(Boolean):[]));
    border.hidden=!outline;
    if(outline)rectStyle(border,outline);
    endpointHandles();
    positionQuickLinks(outline);
    updateLabelCursor();
}
function syncUI() {
    overlay();
    $("saveStencil").disabled = !selected.length;
    $("status").textContent=tool!=="select"?toolLabels[tool] + " · 拖动绘制":selected.length===1?caption(selected[0]):selected.length+" 个对象已选";
    $("undo").disabled=!past.length;$("redo").disabled=!future.length;

    if(showLayers) listLayers();
    else if(!$("panel").hidden) syncProperties();
}
