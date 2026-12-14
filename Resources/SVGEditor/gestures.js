function setTool(value){tool=value;portIndex=null;surface.style.cursor=value==="select"?"default":"crosshair";syncUI();}
const handles={nw:[0,0],n:[.5,0],ne:[1,0],e:[1,.5],se:[1,1],s:[.5,1],sw:[0,1],w:[0,.5],rotate:[.5,0]};
for(const [key,[x,y]] of Object.entries(handles)){
    const h=document.createElement("button");h.type="button";h.className="handle";h.dataset.handle=key;h.tabIndex=-1;
    h.title=key==="rotate"?"旋转（⇧ 每 15°）":"拖动缩放（⇧ 保持比例，⌘ 暂停吸附）";
    h.style.left=x*100+"%";h.style.top=key==="rotate"?"-17px":y*100+"%";
    h.style.cursor=key==="rotate"?"grab":key+"-resize";$("selection").append(h);
}
function snapTargets(nodes=selected){
    const moving=new Set(nodes),parents=new Set(),display=new Map();
    for(const n of nodes)for(let p=n.parentElement;p;p=p.parentElement)parents.add(p);
    const rects=objects().filter(n=>{
        if(n.localName==="g" || parents.has(n))return false;
        for(let p=n;p;p=p.parentElement)if(moving.has(p))return false;
        return visibleOnCanvas(n,display);
    }).map(bounds);
    rects.push(paperBounds());
    return {
        x:rects.flatMap(r=>[r.x,r.x+r.width/2,r.right]).sort((a,b)=>a-b),
        y:rects.flatMap(r=>[r.y,r.y+r.height/2,r.bottom]).sort((a,b)=>a-b)
    };
}
const snapDistance=5;
let resizeGuideTimer;
function nearestGuide(position,targets,tolerance=snapDistance){
    let lo=0,hi=targets.length;
    while(lo<hi){
        const mid=(lo+hi)>>>1;
        if(targets[mid]<position)lo=mid+1;else hi=mid;
    }
    const left=targets[lo-1] ?? -Infinity,right=targets[lo] ?? Infinity;
    const closest=position-left<=right-position?left:right;
    return Math.abs(closest-position)<tolerance?closest:null;
}
function showGuide(axis,at=null){
    const guide=axis==="x"?$("guideX"):$("guideY");
    guide.hidden=at===null;
    if(!guide.hidden)guide.style[axis==="x"?"left":"top"]=at+"px";
}
function hideDragFeedback(){
    containerHint.hidden=true;
    clearTimeout(resizeGuideTimer);
    showGuide("x");showGuide("y");$("resizeSize").hidden=true;
    $("angleGuide").setAttribute("hidden","");
}
function indicateSizeAlignment(axis){
    hideDragFeedback();
    if(!snapping || !selected.length)return;
    const box=union(selected.map(bounds)),position=axis==="x"?box.right:box.bottom;
    const match=nearestGuide(position,snapTargets()[axis],.5);
    if(match===null)return;
    showGuide(axis,match);
    resizeGuideTimer=setTimeout(hideDragFeedback,1000);
}
function snapDelta(axis,delta,box,targets){
    const size=axis==="x"?"width":"height";
    let best=snapDistance,change=0,guideAt=null;
    for(const edge of [0,.5,1]){
        const position=box[axis]+edge*box[size]+delta;
        const target=nearestGuide(position,targets);
        if(target===null)continue;
        const diff=target-position;
        if(Math.abs(diff)<best){best=Math.abs(diff);change=diff;guideAt=target;}
    }
    showGuide(axis,guideAt);
    return delta+change;
}
function down(e){
    if(!art || e.target===$("inline") || (e.button!==0 && e.button!==1))return;
    if(beginLabelSelection(e))return;
    cancelPointerFrame();hideDragFeedback();
    dismissMenu();finishText(true);surface.focus({preventScroll:true});
    const p=screenPoint(e),hit=tool==="select"&&!space&&e.button===0?guardedHit(p,e):null;
    const handle=e.target.dataset.handle,extend=extendsSelection(e);
    const label=hit?.matches(textBoxSelector)?hit.querySelector(":scope > text"):hit;
    const wire=!extend && !e.target.dataset.end && !handle && (!e.altKey || drillsIntoGroup(e)) &&
        (selected.length<2 || !selected.includes(hit))?labelWire(label):null;
    const track=wire && wireLabelTrack(wire);
    const mode=(space || e.button===1)?"pan":tool!=="select"?"draw":e.target.dataset.end?"endpoint":handle?"handle":
        track?"wireLabel":hit?"move":"marquee";
    drag={mode,id:e.pointerId,start:p,hit,handle,extend,camera,moved:false};
    if(mode==="endpoint"){
        drag.endKey=e.target.dataset.end;drag.node=selected[0];
        if(e.target.dataset.index!==undefined)drag.pointIndex=Number(e.target.dataset.index);
        else drag.anchorTarget=model.getElementById(drag.node.getAttribute("data-desk-"+drag.endKey) || "");
    }
    if(mode==="draw" && connectorKinds.includes(tool) && snapping && !e.metaKey)drag.startSite=nearestSite(p,{inside:true});
    if(mode==="move"){
        // A press on a selected object can also start dragging the entire selection.
        drag.pickOnRelease=selected.includes(hit) && (extend || selected.length>1);
        if(!selected.includes(hit))pick(hit,extend);
        drag.clone=e.altKey && !e.metaKey;
    }else if(mode==="wireLabel"){
        drag.label=label;drag.wire=wire;drag.track=track;
        drag.anchor=track.anchor(wireLabelPosition(label));
        drag.affected=new Set([wire]);
        if(!selected.includes(hit))pick(hit);
    }else if(mode==="marquee" && !extend)choose([]);
    e.preventDefault();if(e.isTrusted)surface.setPointerCapture(e.pointerId);
}
function handleMatrix(d,p,shift,targets) {
    const b=d.box,c=boxCenter(b);
    if(d.handle==="rotate"){
        let deg=(Math.atan2(p.y-c.y,p.x-c.x)-Math.atan2(d.start.y-c.y,d.start.x-c.x))*180/Math.PI;
        if(shift)deg=Math.round(deg/15)*15;
        return around(c,new DOMMatrix().rotate(deg));
    }
    const [hx,hy]=handles[d.handle],ox=b.x+(1-hx)*b.width,oy=b.y+(1-hy)*b.height;
    const spanX=b.width<.01?0:(2*hx-1)*b.width,spanY=b.height<.01?0:(2*hy-1)*b.height;
    const minimum=.01;
    let sx=spanX?Math.max(minimum,1+(p.x-d.start.x)/spanX):1;
    let sy=spanY?Math.max(minimum,1+(p.y-d.start.y)/spanY):1;
    if(shift){const ratio=Math.abs(sx-1)>Math.abs(sy-1)?sx:sy;sx=sy=ratio;}
    function match(axis,origin,span,scale){
        if(!span || !targets)return null;
        const edge=origin+span*scale,guide=nearestGuide(edge,targets[axis]);
        if(guide===null)return null;
        const ratio=(guide-origin)/span;
        return ratio<minimum?null:{guide,ratio,distance:Math.abs(guide-edge)};
    }
    const x=match("x",ox,spanX,sx),y=match("y",oy,spanY,sy);
    if(shift && (x || y))sx=sy=(!y || x && x.distance<=y.distance?x:y).ratio;
    else{if(x)sx=x.ratio;if(y)sy=y.ratio;}
    showGuide("x",x && Math.abs(x.guide-ox-spanX*sx)<.05?x.guide:null);
    showGuide("y",y && Math.abs(y.guide-oy-spanY*sy)<.05?y.guide:null);
    const {a, d:scaleY}=art.getScreenCTM(), size=$("resizeSize");
    const units=n=>Math.round(n*10)/10;
    size.textContent="宽 "+units(b.width*sx/Math.abs(a))+" · 高 "+units(b.height*sy/Math.abs(scaleY));
    size.style.left=Math.max(70,Math.min(surface.clientWidth-70,p.x))+"px";
    size.style.top=Math.max(30,p.y-12)+"px";
    size.hidden=false;
    return around(point(ox,oy),new DOMMatrix().scale(sx,sy));
}
function constrainLine(start,end){
    const dx=end.x-start.x,dy=end.y-start.y,step=Math.PI/4;
    const angle=Math.round(Math.atan2(dy,dx)/step)*step;
    const x=Math.cos(angle),y=Math.sin(angle),length=dx*x+dy*y;
    return point(start.x+length*x,start.y+length*y);
}
function snapLineBend(p,a,b,previous){
    let best=null;
    function consider(at,key,axes=1){
        const dx=Math.abs(at.x-p.x),dy=Math.abs(at.y-p.y),distance=Math.hypot(dx,dy);
        const limit=key===previous?snapDistance*1.5:snapDistance;
        if((axes===2?Math.max(dx,dy):distance)>limit ||
            Math.min(Math.hypot(at.x-a.x,at.y-a.y),Math.hypot(at.x-b.x,at.y-b.y))<snapDistance)return;
        // Keep a captured guide through small pointer movements, but let a corner
        // take over when both of its axes are within range.
        const cost=distance-(key===previous?snapDistance*.5:0);
        if(!best || axes>best.axes || axes===best.axes && cost<best.cost)best={at,key,axes,cost};
    }
    for(const [i,anchor] of [a,b].entries()){
        const other=i===0?b:a;
        consider(point(anchor.x,p.y),"x"+i);
        consider(point(p.x,anchor.y),"y"+i);
        consider(point(anchor.x,other.y),"corner"+i,2);
    }
    // The bends that make a right angle lie on the circle with AB as its diameter.
    const cx=(a.x+b.x)/2,cy=(a.y+b.y)/2,radius=Math.hypot(b.x-a.x,b.y-a.y)/2;
    const distance=Math.hypot(p.x-cx,p.y-cy);
    if(distance && radius){
        const scale=radius/distance;
        consider(point(cx+(p.x-cx)*scale,cy+(p.y-cy)*scale),"right-angle");
    }
    return best;
}
function showBendGuides(at,a,b){
    showGuide("x",at && [a,b].some(p=>Math.abs(p.x-at.x)<.001)?at.x:null);
    showGuide("y",at && [a,b].some(p=>Math.abs(p.y-at.y)<.001)?at.y:null);
    const guide=$("angleGuide");
    guide.setAttribute("hidden","");
    if(!at)return;
    const ax=a.x-at.x,ay=a.y-at.y,bx=b.x-at.x,by=b.y-at.y;
    const al=Math.hypot(ax,ay),bl=Math.hypot(bx,by);
    if(!al || !bl || Math.abs(ax*bx+ay*by)>al*bl*1e-6)return;
    const ux=ax/al,uy=ay/al,vx=bx/bl,vy=by/bl;
    const size=Math.min(12,al/3,bl/3);
    const corner=point(at.x+size*(ux+vx),at.y+size*(uy+vy));
    setChangedAttribute($("angleMark"),"d",`M${at.x+size*ux} ${at.y+size*uy}L${corner.x} ${corner.y}L${at.x+size*vx} ${at.y+size*vy}`);
    setAttrs($("angleValue"),{x:at.x+25*(ux+vx),y:at.y+25*(uy+vy)});
    guide.removeAttribute("hidden");
}
function dragLinePoint(d,v,m,dx,dy,withSnapping){
    const index=d.pointIndex;
    if(!d.vertices){
        d.vertices=wireVertices(v);
        if(d.endKey==="segment"){
            const a=d.vertices[index-1],b=d.vertices[index];
            d.vertices.splice(index,0,point((a.x+b.x)/2,(a.y+b.y)/2));
        }
        d.pointStart=d.vertices[index].matrixTransform(m);
    }
    const pointer=point(d.pointStart.x+dx,d.pointStart.y+dy);
    const a=d.vertices[index-1].matrixTransform(m),b=d.vertices[index+1].matrixTransform(m);
    const match=withSnapping?snapLineBend(pointer,a,b,d.bendGuide):null;
    d.bendGuide=match?.key;
    showBendGuides(match?.at,a,b);
    d.vertices[index]=(match?.at || pointer).matrixTransform(m.inverse());
    if(v.localName==="line")previewBentLine(d.node,v,d.vertices);
    else writeVertices(v,d.vertices);
    syncArrowShaft(d.node,false);
    d.affected ??= affectedConnections([d.node]);
    if(d.affected.size)updateConnections(false,d.affected);
}
function move(e){
    const d=drag;
    if(!d){
        if(connectorKinds.includes(tool) && art)showSite(snapping && !e.metaKey?nearestSite(screenPoint(e),{inside:true}):null);
        return;
    }
    if(d.id!==e.pointerId)return;
    const p=screenPoint(e);let dx=p.x-d.start.x,dy=p.y-d.start.y;
    if(!d.moved && Math.hypot(dx,dy)<3)return;
    if(!d.moved && (d.mode==="move" || d.mode==="handle")){
        if(d.clone)duplicate(false);
        d.box=union(selected.map(bounds));
        d.moving=d.mode==="move" && !d.clone ? containerMoveNodes(selected) : selected;
        d.states=d.mode==="handle" && d.handle!=="rotate"?resizeStates(selected):d.moving.map(transformState).filter(Boolean);
        if(!d.box || !d.states.length)return;
    }
    d.moved=true;
    switch(d.mode){
    case "pan":{
        const m=art.getScreenCTM();camera=new DOMRect(d.camera.x-dx/m.a,d.camera.y-dy/m.d,d.camera.width,d.camera.height);viewCamera();break;}
    case "wireLabel":{
        d.fraction=d.track.nearest(point(d.anchor.x+dx,d.anchor.y+dy));
        setWireLabelPosition(preview.get(d.label),d.fraction);
        updateConnections(false,d.affected);overlay();break;}
    case "endpoint":{
        const v=preview.get(d.node),m=v?.getScreenCTM();
        if(!m || Math.abs(m.a*m.d-m.b*m.c)<1e-10)break;
        if(d.pointIndex!==undefined){
            dragLinePoint(d,v,m,dx,dy,snapping && !e.metaKey);overlay();break;
        }
        const inverse=m.inverse(),pair=ends(v);
        if(d.endKey==="bend")v.setAttribute("data-desk-bend",round(p.matrixTransform(inverse).x));
        else{
            const i=d.endKey==="start"?0:1,opposite=pair[1-i].matrixTransform(m);
            const placement=snapping && !e.metaKey?alignEndpoint(p,opposite,nearestSite(p,{
                skip:d.node,preferred:d.site?.n || d.anchorTarget
            })):{p,site:null};
            d.site=placement.site;showSite(d.site);
            showGuide("x",placement.axis==="x"?opposite.x:null);
            showGuide("y",placement.axis==="y"?opposite.y:null);
            pair[i]=placement.p.matrixTransform(inverse);
        }
        writeEnds(v,...pair);syncArrowShaft(d.node,false);overlay();break;}
    case "draw":case "marquee":
        if(d.mode==="draw" && connectorKinds.includes(tool)){
            d.endSite=snapping && !e.metaKey?nearestSite(p,{inside:true,preferred:d.endSite?.n}):null;
            const start=d.startSite?.p || d.start;
            d.end=p;
            if(e.shiftKey && !d.endSite && (tool==="line" || tool==="arrow"))d.end=constrainLine(start,p);
            const placement=snapping && !e.metaKey && !e.shiftKey?alignEndpoint(d.end,start,d.endSite):{p:d.endSite?.p || d.end,site:d.endSite};
            d.endSite=placement.site;d.end=placement.p;showSite(d.endSite);
            showGuide("x",placement.axis==="x"?start.x:null);
            showGuide("y",placement.axis==="y"?start.y:null);
            guideLine(start,d.end,tool);break;
        }
        if(d.mode==="draw" && e.shiftKey && tool!=="text"){
            const side=Math.max(Math.abs(dx),Math.abs(dy));p.x=d.start.x+Math.sign(dx || 1)*side;p.y=d.start.y+Math.sign(dy || 1)*side;
        }
        d.end=p;$("marquee").hidden=false;rectStyle($("marquee"),rectBetween(d.start,p));break;
    case "handle":case "move":{
        const targets=snapping && !e.metaKey && d.handle!=="rotate"?(d.targets ??= snapTargets(d.moving)):null;
        if(d.mode==="move"){
            const horizontal=!e.shiftKey || Math.abs(dx)>Math.abs(dy);
            const vertical=!e.shiftKey || !horizontal;
            if(targets && horizontal)dx=snapDelta("x",dx,d.box,targets.x);else showGuide("x");
            if(targets && vertical)dy=snapDelta("y",dy,d.box,targets.y);else showGuide("y");
            if(!horizontal)dx=0;
            if(!vertical)dy=0;
        }
        const m=d.mode==="handle"?handleMatrix(d,p,e.shiftKey,targets):translate(dx,dy);
        if(d.mode==="move")indicateContainer(new DOMRect(d.box.x+dx,d.box.y+dy,d.box.width,d.box.height),selected);
        d.affected ??= affectedConnections(d.states.map(st=>st.n));
        for(const st of d.states)transform(st,m,false);
        if(d.affected.size)updateConnections(false,d.affected);
        overlay();break;}
    }
}
let pendingPointer=null,pointerFrame=0;
function cancelPointerFrame(){
    if(pointerFrame)cancelAnimationFrame(pointerFrame);
    pointerFrame=0;pendingPointer=null;
}
function queuePointer(event){
    if(moveLabelSelection(event))return;
    if(drag?event.pointerId!==drag.id:!art || !connectorKinds.includes(tool))return;
    pendingPointer=event;
    if(!pointerFrame)pointerFrame=requestAnimationFrame(()=>{
        const latest=pendingPointer;
        pointerFrame=0;pendingPointer=null;
        if(latest)move(latest);
    });
}
function insertAt(d,p){
    const kind=tool;let a=inRoot(d.startSite?.p || d.start),b=inRoot(d.end || p);
    if(!d.moved){const w=baseBox.width*.18,h=baseBox.height*.13;
        if(connectorKinds.includes(kind)){b=point(a.x+w,a.y);}
        else if(kind!=="text"){b=point(a.x+w/2,a.y+h/2);a=point(a.x-w/2,a.y-h/2);}
    }
    const n=createShape(kind,a,b);
    if(connectorKinds.includes(kind)){bindSite(n,"start",d.startSite);if(d.moved)bindSite(n,"end",d.endSite);}
    model.documentElement.append(n);selected=[n];if(!repeatTool){tool="select";surface.style.cursor="default";}editDone();
    if(kind==="text")editText(n,{selectAll:true});
}
function end(e){
    if(endLabelSelection(e))return;
    const d=drag;if(!d || (e && d.id!==e.pointerId))return;
    const latest=pendingPointer;
    cancelPointerFrame();
    if(e?.type==="pointerup"){
        if((d.mode==="endpoint" || d.mode==="wireLabel") && (d.moved || latest))move(e);
        else if(latest)move(latest);
    }
    drag=null;hideDragFeedback();showSite(null);$("wire").setAttribute("hidden","");$("marquee").hidden=true;
    if(!e || e.type!=="pointerup"){if(d.moved && d.mode!=="pan")loadModel(false);else overlay();return;}
    if(d.mode==="pan")overlay();
    if(d.mode==="move" && !d.moved && d.pickOnRelease){pick(d.hit,d.extend);return;}
    const p=screenPoint(e);
    if(d.mode==="endpoint" && d.moved){
        const v=preview.get(d.node);
        if(d.pointIndex!==undefined){
            if(!d.vertices)return;
            const vertices=wireVertices(v);
            if(d.node.localName==="line"){
                const wire=bendLine(d.node,vertices),style=v.getAttribute("style");
                if(style!==null)wire.setAttribute("style",style);
                selected=[wire];
            }else writeVertices(d.node,vertices);
        }else{
            if(d.endKey==="bend")d.node.setAttribute("data-desk-bend",v.getAttribute("data-desk-bend"));
            else bindSite(d.node,d.endKey,d.site);
            writeEnds(d.node,...ends(v));
        }
        editDone();
    }else if(d.mode==="wireLabel" && d.moved){
        setWireLabelPosition(d.label,d.fraction);
        updateConnections(true,d.affected);commit();
    }else if(d.mode==="draw")insertAt(d,p);
    else if(d.mode==="marquee" && d.moved){
        const b=rectBetween(d.start,p);
        const inside=selectionUnits().filter(n=>{const r=bounds(n);return r.left>=b.left && r.right<=b.right && r.top>=b.top && r.bottom<=b.bottom;});
        choose(d.extend?[...selected,...inside]:inside);
    }else if(("handle"===d.mode || "move"===d.mode) && d.moved){
        for(const st of d.states){const value=st.v.getAttribute("transform");if(value)st.n.setAttribute("transform",value);}
        updateConnections(true,d.affected);commit();
    }
}
function beginLabel(n, at){
    if(!n || locked(n))return;
    const text=n.matches("text,tspan,textPath")?n:n.querySelector("text");
    if(text){editText(text,{at});return;}
    if(n.hasAttribute("data-desk-connector") || n.matches("line,polyline")){
        const id=ensureID(n);
        let label=[...model.documentElement.querySelectorAll("text[data-desk-label-for]")].find(t=>t.getAttribute("data-desk-label-for")===id);
        const existing=!!label;
        if(!label){const c=point(0,0);label=createShape("text",c,c);setAttrs(label,{"data-desk-label-for":id,"text-anchor":"middle","dominant-baseline":"central"});n.after(label);selected=[label];editDone();}
        editText(label,{at,selectAll:!existing});return;
    }
    if(n.matches("switch,foreignObject,image,use"))return;
    const view=preview.get(n), c=boxCenter(bounds(n)).matrixTransform(view.parentElement.getScreenCTM().inverse());
    const group=shape("g",{"data-desk-group":"1"}),label=createShape("text",c,c);
    setAttrs(label,{"text-anchor":"middle","dominant-baseline":"central"});
    if(n.matches(frameShapes))group.setAttribute("data-desk-resize","frame");
    n.before(group);group.append(n,label);selected=[group];editDone();editText(label,{selectAll:true});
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
surface.addEventListener("pointerdown",down);surface.addEventListener("pointermove",queuePointer);
for(const ev of ["pointerup","pointercancel","lostpointercapture"])surface.addEventListener(ev,end);
surface.addEventListener("dblclick",e=>{
    if(!art || tool!=="select" || e.metaKey || e.shiftKey || e.altKey || e.target===$("inline"))return;
    const p=screenPoint(e),hit=frame.contentDocument.elementFromPoint(p.x,p.y);
    if(hit?.namespaceURI==="http://www.w3.org/1999/xhtml" && hit.closest("foreignObject")){
        const entry=original.get(hit);
        if(entry && !entry.childElementCount && entry.textContent.trim() && !locked(entry)){editText(entry,{at:p});return;}
    }
    const leaf=original.get(hit?.closest("tspan,textPath,text"));beginLabel(leaf || hitAt(p),p);
});
const wheelStage = $("stage");
function panCanvasFromWheel(x, y) {
    const matrix = art?.getScreenCTM();
    if (!matrix || !matrix.a || !matrix.d || (!x && !y)) return;
    camera = new DOMRect(camera.x + x / matrix.a, camera.y + y / matrix.d, camera.width, camera.height);
    viewCamera();
}

wheelStage.addEventListener("wheel", event => {
    if (!art || raw || suspended) return;
    event.preventDefault();
    const { deltaX, deltaY, shiftKey } = event;
    if (event.metaKey || event.altKey || event.ctrlKey) {
        zoom(Math.exp(Math.max(-.08, Math.min(.08, -deltaY * .001))), screenPoint(event));
        return;
    }
    // Some devices already send Shift-scroll as a horizontal delta.
    const horizontal = shiftKey && Math.abs(deltaY) > Math.abs(deltaX) ? deltaY : deltaX;
    const unit = event.deltaMode === 1 ? 16 : event.deltaMode === 2 ? wheelStage.clientHeight : 1;
    panCanvasFromWheel(horizontal * unit, shiftKey ? 0 : deltaY * unit);
}, { passive: false });
