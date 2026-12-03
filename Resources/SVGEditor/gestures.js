function setTool(value){tool=value;surface.style.cursor=value==="select"?"default":"crosshair";syncUI();}
const handles={nw:[0,0],n:[.5,0],ne:[1,0],e:[1,.5],se:[1,1],s:[.5,1],sw:[0,1],w:[0,.5],rotate:[.5,0]};
for(const [key,[x,y]] of Object.entries(handles)){
    const h=document.createElement("button");h.type="button";h.className="handle";h.dataset.handle=key;h.tabIndex=-1;
    h.title=key==="rotate"?"旋转（⇧ 每 15°）":"拖动缩放（⇧ 保持比例）";
    h.style.left=x*100+"%";h.style.top=key==="rotate"?"-17px":y*100+"%";
    h.style.cursor=key==="rotate"?"grab":key+"-resize";$("selection").append(h);
}
function candidates(){
    return objects().filter(n=>n.localName!=="g" && !locked(n) && !n.closest('[display="none"]') && preview.get(n)?.getClientRects().length);
}
function snapTargets(){
    const rs=candidates().filter(n=>!selected.some(s=>s.contains(n)||n.contains(s))).map(bounds);rs.push(paperBounds());
    return {x:rs.flatMap(r=>[r.x,r.x+r.width/2,r.right]),y:rs.flatMap(r=>[r.y,r.y+r.height/2,r.bottom])};
}
function snapDelta(axis,delta,box,targets){
    const guide=axis==="x"?$("guideX"):$("guideY"),size=axis==="x"?"width":"height";
    let best=5,change=0,guideAt;
    for(const edge of [0,.5,1]) for(const target of targets){
        const diff=target-(box[axis]+edge*box[size]+delta);
        if(Math.abs(diff)<best){best=Math.abs(diff);change=diff;guideAt=target;}
    }
    guide.hidden=guideAt===undefined;
    if(!guide.hidden)guide.style[axis==="x"?"left":"top"]=guideAt+"px";
    return delta+change;
}
function down(e){
    if(!art || e.target===$("inline") || (e.button!==0 && e.button!==1))return;
    dismissMenu();finishText(true);surface.focus({preventScroll:true});
    const p=screenPoint(e),hit=hitAt(p,e.metaKey),handle=e.target.dataset.handle;
    const mode=(space || e.button===1)?"pan":tool!=="select"?"draw":e.target.dataset.end?"endpoint":handle?"handle":hit?"move":"marquee";
    drag={mode,id:e.pointerId,start:p,hit,handle,before:[...selected],camera,moved:false};
    if(mode==="endpoint"){drag.endKey=e.target.dataset.end;drag.node=selected[0];}
    if(mode==="draw" && connectorKinds.includes(tool))drag.startSite=nearestSite(p);
    if(mode==="move"){
        if(e.shiftKey && selected.includes(hit)){choose(selected.filter(n=>n!==hit));drag=null;return;}
        if(!selected.includes(hit))choose(e.shiftKey?[...selected,hit]:[hit]);
        drag.clone=e.altKey;
    }else if(mode==="marquee" && !e.shiftKey)choose([]);
    if(mode==="move" || mode==="handle"){
        drag.box=union(selected.map(bounds));
        drag.states=mode==="handle" && handle!=="rotate" ? resizeStates(selected) : selected.map(transformState).filter(Boolean);
        if(mode==="move" && snapping)drag.targets=snapTargets();
    }
    e.preventDefault();if(e.isTrusted)surface.setPointerCapture(e.pointerId);
}
function handleMatrix(d,p,shift) {
    const b=d.box,c=boxCenter(b);
    if(d.handle==="rotate"){
        let deg=(Math.atan2(p.y-c.y,p.x-c.x)-Math.atan2(d.start.y-c.y,d.start.x-c.x))*180/Math.PI;
        if(shift)deg=Math.round(deg/15)*15;
        return around(c,new DOMMatrix().rotate(deg));
    }
    const [hx,hy]=handles[d.handle],ox=b.x+(1-hx)*b.width,oy=b.y+(1-hy)*b.height;
    let sx=hx===.5 || b.width<.01?1:Math.max(.01,(p.x-ox)/((2*hx-1)*b.width));
    let sy=hy===.5 || b.height<.01?1:Math.max(.01,(p.y-oy)/((2*hy-1)*b.height));
    if(shift){const ratio=Math.abs(sx-1)>Math.abs(sy-1)?sx:sy;sx=sy=ratio;}
    return around(point(ox,oy),new DOMMatrix().scale(sx,sy));
}
function move(e){
    const d=drag;
    if(!d){if(connectorKinds.includes(tool) && art)showSite(nearestSite(screenPoint(e)));return;}
    if(d.id!==e.pointerId)return;
    const p=screenPoint(e);let dx=p.x-d.start.x,dy=p.y-d.start.y;
    if(!d.moved && Math.hypot(dx,dy)<3)return;
    if(!d.moved && d.clone){duplicate(false);d.states=selected.map(transformState).filter(Boolean);}
    d.moved=true;
    switch(d.mode){
    case "pan":{
        const m=art.getScreenCTM();camera=new DOMRect(d.camera.x-dx/m.a,d.camera.y-dy/m.d,d.camera.width,d.camera.height);viewCamera();break;}
    case "endpoint":{
        const v=preview.get(d.node),m=v.getScreenCTM(), q=p.matrixTransform(m.inverse()),pair=ends(v);
        if(d.endKey==="bend")v.setAttribute("data-desk-bend",round(q.x));
        else{d.site=nearestSite(p,d.node);showSite(d.site);pair[d.endKey==="start"?0:1]=(d.site?.p || p).matrixTransform(m.inverse());}
        writeEnds(v,...pair);overlay();break;}
    case "draw":case "marquee":
        if(d.mode==="draw" && (connectorKinds.includes(tool) || tool==="line")){
            d.endSite=tool==="line"?null:nearestSite(p);showSite(d.endSite);
            guideLine(d.startSite?.p || d.start,d.endSite?.p || p,tool);break;
        }
        if(d.mode==="draw" && e.shiftKey && !["line","arrow","elbow","text"].includes(tool)){
            const side=Math.max(Math.abs(dx),Math.abs(dy));p.x=d.start.x+Math.sign(dx || 1)*side;p.y=d.start.y+Math.sign(dy || 1)*side;
        }
        d.end=p;$("marquee").hidden=false;rectStyle($("marquee"),rectBetween(d.start,p));break;
    case "handle":case "move":{
        if(d.mode==="move" && d.targets && !e.metaKey){dx=snapDelta("x",dx,d.box,d.targets.x);dy=snapDelta("y",dy,d.box,d.targets.y);}
        if(e.shiftKey && d.mode==="move"){if(Math.abs(dx)>Math.abs(dy))dy=0;else dx=0;}
        const m=d.mode==="handle"?handleMatrix(d,p,e.shiftKey):translate(dx,dy);
        for(const st of d.states)transform(st,m,false);
        updateConnections(false);overlay();break;}
    }
}
function insertAt(d,p){
    const kind=tool;let a=inRoot(d.start),b=inRoot(d.end || p);
    if(!d.moved){const w=baseBox.width*.18,h=baseBox.height*.13;
        if(["line","arrow","elbow"].includes(kind)){b=point(a.x+w,a.y);}
        else if(kind!=="text"){b=point(a.x+w/2,a.y+h/2);a=point(a.x-w/2,a.y-h/2);}
    }
    const n=createShape(kind,a,b);
    if(connectorKinds.includes(kind)){bindSite(n,"start",d.startSite);if(d.moved)bindSite(n,"end",d.endSite || nearestSite(p));}
    model.documentElement.append(n);selected=[n];if(!repeatTool){tool="select";surface.style.cursor="default";}editDone();
    if(kind==="text")editText(n);
}
function end(e){
    const d=drag;if(!d || (e && d.id!==e.pointerId))return;
    drag=null;showSite(null);$("wire").hidden=true;$("guideX").hidden=$("guideY").hidden=$("marquee").hidden=true;
    if(!e || e.type!=="pointerup"){if(d.moved && d.mode!=="pan")loadModel(false);return;}
    const p=screenPoint(e);
    if(d.mode==="endpoint" && d.moved){
        const v=preview.get(d.node);
        if(d.endKey==="bend")d.node.setAttribute("data-desk-bend",v.getAttribute("data-desk-bend"));
        else bindSite(d.node,d.endKey,d.site);
        writeEnds(d.node,...ends(v));editDone();
    }else if(d.mode==="draw")insertAt(d,p);
    else if(d.mode==="marquee" && d.moved){
        const b=rectBetween(d.start,p);
        const inside=candidates().filter(n=>{const r=bounds(n);return r.left>=b.left && r.right<=b.right && r.top>=b.top && r.bottom<=b.bottom;});
        choose([...(e.shiftKey?d.before:[]),...inside.map(n=>n.closest('[data-desk-group="1"]') || n)]);
    }else if(("handle"===d.mode || "move"===d.mode) && d.moved){
        for(const st of d.states){const value=st.v.getAttribute("transform");if(value)st.n.setAttribute("transform",value);}
        updateConnections(true);commit();
    }
}
function beginLabel(n){
    if(!n || locked(n))return;
    const text=n.matches("text,tspan")?n:n.querySelector("text");
    if(text){editText(text);return;}
    if(n.hasAttribute("data-desk-connector") || n.localName==="line"){
        const id=ensureID(n);
        let label=[...model.documentElement.querySelectorAll("text[data-desk-label-for]")].find(t=>t.getAttribute("data-desk-label-for")===id);
        if(!label){const c=point(0,0);label=createShape("text",c,c);setAttrs(label,{"data-desk-label-for":id,"text-anchor":"middle",dy:"-0.35em"});n.after(label);selected=[label];editDone();}
        editText(label);return;
    }
    if(n.matches("switch,foreignObject,image,use"))return;
    const view=preview.get(n), c=boxCenter(bounds(n)).matrixTransform(view.parentElement.getScreenCTM().inverse());
    const group=shape("g",{"data-desk-group":"1"}),label=createShape("text",c,c);
    setAttrs(label,{"text-anchor":"middle","dominant-baseline":"central"});
    if(n.matches(frameShapes))group.setAttribute("data-desk-resize","frame");
    n.before(group);group.append(n,label);selected=[group];editDone();editText(label);
}
function refreshLabelFallback(n) {
    const foreign=n.closest("foreignObject"), sw=foreign?.parentElement;
    if(sw?.localName!=="switch")return;
    const old=foreign.nextElementSibling;
    if(!old || (!old.matches("image,text") && !old.hasAttribute("data-desk-text-fallback")))return;
    const html=preview.get(foreign),m=preview.get(sw).getScreenCTM(),inverse=m.inverse();
    const scale=Math.hypot(m.a,m.b);if(!scale)return;
    const fallback=shape("g",{"data-desk-text-fallback":"1"}),doc=frame.contentDocument;
    const walker=doc.createTreeWalker(html,NodeFilter.SHOW_TEXT);
    // Preserve the displayed line breaks and font runs in readers that use the alternate SVG branch.
    while(walker.nextNode()){
        const run=walker.currentNode,style=frame.contentWindow.getComputedStyle(run.parentElement);
        for(const word of run.data.matchAll(/\S+/gu)){
            const range=doc.createRange();range.setStart(run,word.index);range.setEnd(run,word.index+word[0].length);
            const r=range.getBoundingClientRect();if(!r.width || !r.height)continue;
            const at=point(r.left,r.top+r.height*.8).matrixTransform(inverse);
            const text=shape("text",{x:round(at.x),y:round(at.y),"font-family":style.fontFamily,"font-size":parseFloat(style.fontSize),
                "font-weight":style.fontWeight,"font-style":style.fontStyle,fill:style.color,textLength:round(r.width/scale),lengthAdjust:"spacingAndGlyphs"});
            text.textContent=word[0];fallback.append(text);
        }
    }
    if(fallback.children.length || !html.textContent.trim())old.replaceWith(fallback);
}
function editText(n) {
    n=n.closest('text[data-desk-lines="1"]') || n;
    if(n.childElementCount && !plainLabel(n)){
        const part=[...n.querySelectorAll("tspan")].find(t=>!t.childElementCount);
        if(!part)return;n=part;
    }
    const input=$("inline"), b=bounds(n); inlineText=n;inlineBaseline=source;input.hidden=false;
    input.style.left=Math.max(0,Math.min(surface.clientWidth-100,b.left))+"px";
    input.style.top=Math.max(0,Math.min(surface.clientHeight-30,b.top))+"px";
    input.style.width=Math.min(surface.clientWidth,Math.max(100,b.width+28))+"px";
    input.value=labelValue(n);fitTextInput();input.focus();input.select();
}
let inlineBaseline=null, inlineHistory=false;
function syncInline(){
    if(!inlineText)return;
    const input=$("inline");
    if(!plainLabel(inlineText))input.value=input.value.replace(/[\r\n]+/g," ");
    if(labelValue(inlineText)===input.value)return;
    writeLabel(inlineText,input.value);fitTextInput();
    refreshLabelFallback(inlineText);
    if(!inlineHistory){remember(past,inlineBaseline);future.length=0;inlineHistory=true;}
    updateConnections(true);send(serialize());syncUI();
}
function finishText(save) {
    if(!inlineText)return;
    if(save)syncInline();
    inlineText=null;$("inline").hidden=true;
    if(!save && inlineHistory){past.pop();send(inlineBaseline);inlineHistory=false;loadModel(false);}
    inlineHistory=false;inlineBaseline=null;
}
$("inline").oninput=syncInline;
surface.addEventListener("pointerdown",down);surface.addEventListener("pointermove",move);
for(const ev of ["pointerup","pointercancel","lostpointercapture"])surface.addEventListener(ev,end);
surface.addEventListener("dblclick",e=>{
    if(!art || e.target===$("inline"))return;
    const p=screenPoint(e),hit=frame.contentDocument.elementFromPoint(p.x,p.y);
    if(hit?.namespaceURI==="http://www.w3.org/1999/xhtml" && hit.closest("foreignObject")){
        const entry=original.get(hit);
        if(entry && !entry.childElementCount && entry.textContent.trim() && !locked(entry)){editText(entry);return;}
    }
    const leaf=original.get(hit?.closest("tspan,text"));beginLabel(leaf || hitAt(p));
});
surface.addEventListener("wheel", e=>{
    if(!art)return;e.preventDefault();
    if(e.ctrlKey || e.metaKey || e.altKey)zoom(Math.exp(-e.deltaY*.012),screenPoint(e));
    else {const m=art.getScreenCTM();camera=new DOMRect(camera.x+e.deltaX/m.a,camera.y+e.deltaY/m.d,camera.width,camera.height);viewCamera();}
},{passive:false});
