const ports={n:[.5,0],e:[1,.5],s:[.5,1],w:[0,.5]};
function portGeometry(n){
    const v=preview.get(n);if(!v || !v.getClientRects().length)return null;
    const m=v.getScreenCTM(),b=v.getBBox();
    return m && (b.width || b.height)?{v,m,b}:null;
}
function portPoints(n){
    const geometry=portGeometry(n);if(!geometry)return [];
    const {m,b}=geometry;
    return Object.entries(ports).map(([side,[x,y]])=>({n,side,p:point(b.x+x*b.width,b.y+y*b.height).matrixTransform(m)}));
}
function portEdges(n){
    if(!n.matches("rect,image,g"))return [];
    const frame=n.localName==="g"?frameMembers(n)?.[0]:null;
    const geometry=portGeometry(frame?.localName==="rect"?frame:n);if(!geometry)return [];
    const {v,m,b}=geometry;
    if(!b.width || !b.height)return [];
    // A rounded rectangle's straight edges end where the corner curves start.
    const rx=Math.min(b.width/2,v.rx?.baseVal.value || (!v.hasAttribute("rx")?v.ry?.baseVal.value:0) || 0);
    const ry=Math.min(b.height/2,v.ry?.baseVal.value || (!v.hasAttribute("ry")?v.rx?.baseVal.value:0) || 0);
    const left=b.x,top=b.y,right=left+b.width,bottom=top+b.height;
    const sides={
        n:[[left+rx,top],[right-rx,top]],s:[[left+rx,bottom],[right-rx,bottom]],
        w:[[left,top+ry],[left,bottom-ry]],e:[[right,top+ry],[right,bottom-ry]]
    };
    return Object.entries(sides).map(([side,[a,b]])=>({
        n,side,a:point(...a).matrixTransform(m),b:point(...b).matrixTransform(m)
    }));
}
function siteAt(edge,offset){
    const {n,side,a,b}=edge;
    return {n,side,edge,offset,p:point(a.x+(b.x-a.x)*offset,a.y+(b.y-a.y)*offset)};
}
function projectToEdge(p,edge){
    const {a,b}=edge,dx=b.x-a.x,dy=b.y-a.y,len=dx*dx+dy*dy;
    const t=len?((p.x-a.x)*dx+(p.y-a.y)*dy)/len:.5;
    return siteAt(edge,Math.max(0,Math.min(1,t)));
}
function linkable(n){return n && !isLine(n) && !locked(n);}
function canSnapTo(n){return linkable(n) && !n.closest(containerSelector) && n.matches("rect,image,g,ellipse,circle,polygon,path,use,switch,foreignObject");}
const portRadius=12;
let portIndex=null;
function nearestSite(p,{skip,preferred,inside=false}={}){
    const direct=hitAt(p,false,false),display=new Map();
    portIndex ??= objects().filter(n=>canSnapTo(n) &&
        (n.localName!=="g" || n.hasAttribute("data-desk-group")) && visibleOnCanvas(n,display)).map(n=>({n,b:bounds(n)}));
    let nearest=null,best=Infinity;
    for(const candidate of portIndex){
        const {n,b}=candidate;
        if(n===skip || !b.width || !b.height || p.x<b.left-portRadius || p.x>b.right+portRadius ||
            p.y<b.top-portRadius || p.y>b.bottom+portRadius)continue;
        const edges=(candidate.edges ??= portEdges(n));
        const sites=edges.length?edges.map(edge=>projectToEdge(p,edge)):(candidate.points ??= portPoints(n));
        for(const site of sites){
            const diff=Math.hypot(p.x-site.p.x,p.y-site.p.y);
            // Keep a held edge through small pointer jitter, especially beside inset cards.
            const cost=diff-(n===preferred?2:n===direct ? .01 : 0);
            if(diff<=portRadius && cost<=best){best=cost;nearest=site;}
        }
    }
    if(nearest || !inside)return nearest;
    const target=hitStack(p).find(n=>n!==skip && canSnapTo(n));
    if(!target)return null;
    // Starting a new connector well inside a box still offers an automatic side.
    const site=portPoints(target).sort((a,b)=>Math.hypot(a.p.x-p.x,a.p.y-p.y)-Math.hypot(b.p.x-p.x,b.p.y-p.y))[0];
    return site?{...site,floating:true}:null;
}
function alignEndpoint(p,opposite,site){
    const start=site?.p || p,edge=site?.edge;
    let best=null,distance=Infinity;
    for(const axis of ["x","y"]){
        if(Math.abs(start[axis]-opposite[axis])>=snapDistance)continue;
        let aligned=point(start.x,start.y),anchor=site;
        if(edge){
            const span=edge.b[axis]-edge.a[axis];
            if(Math.abs(span)>.001){
                const ratio=(opposite[axis]-edge.a[axis])/span;
                if(ratio<0 || ratio>1)continue;
                anchor=siteAt(edge,ratio);aligned=anchor.p;
            }
        }else if(!site)aligned[axis]=opposite[axis];
        if(Math.abs(aligned[axis]-opposite[axis])>.01 || Math.hypot(aligned.x-opposite.x,aligned.y-opposite.y)<.5)continue;
        const shift=Math.hypot(aligned.x-start.x,aligned.y-start.y);
        if(shift<snapDistance && shift<distance){best={p:aligned,site:anchor,axis};distance=shift;}
    }
    return best || {p:start,site};
}
function ends(v){
    if(!v)return null;
    if(v.localName==="polyline"){
        const pts=v.points;if(pts.numberOfItems<2)return null;
        const a=pts.getItem(0),b=pts.getItem(pts.numberOfItems-1);return [point(a.x,a.y),point(b.x,b.y)];
    }
    if(v.localName==="line")return [point(v.x1.baseVal.value,v.y1.baseVal.value),point(v.x2.baseVal.value,v.y2.baseVal.value)];
    if(v.localName==="path" && v.hasAttribute("data-desk-ends")){
        const a=v.getAttribute("data-desk-ends").split(" ").map(Number);
        if(a.length===4 && a.every(Number.isFinite))return [point(a[0],a[1]),point(a[2],a[3])];
    }
    return null;
}
function isElbow(n){
    return n.localName==="polyline" && n.getAttribute("data-desk-connector")==="elbow";
}
function wireRoute(n) {
    if (isElbow(n)) return "elbow";
    if (n.localName === "line") return "line";
    return n.hasAttribute("data-desk-ends") ? "curve" : "";
}

$("routing").onchange = event => {
    const route = event.target.value;
    const tag = {line:"line", elbow:"polyline", curve:"path"}[route];
    if (!tag) return;
    const geometry = new Set(["x1","y1","x2","y2","points","d","data-desk-bend","data-desk-ends","data-desk-connector"]);
    selected = selected.map(wire => {
        const pair = ends(preview.get(wire));
        if (!pair || wireRoute(wire) === route) return wire;
        const replacement = shape(tag, {"data-desk-connector":route});
        for (const attr of wire.attributes) {
            if (!geometry.has(attr.name)) replacement.setAttributeNS(attr.namespaceURI, attr.name, attr.value);
        }
        if (!replacement.hasAttribute("fill")) replacement.setAttribute("fill", "none");
        replacement.append(...wire.childNodes);
        writeEnds(replacement, ...pair);
        wire.replaceWith(replacement);
        return replacement;
    });
    editDone();
};

$("autoRoute").onclick = () => {
    for (const wire of selected) {
        const pair = ends(preview.get(wire));
        if (!pair || !wire.matches("[data-desk-start],[data-desk-end]")) continue;
        for (const key of ["start", "end"]) {
            const target = model.getElementById(wire.getAttribute("data-desk-" + key) || "");
            if (target) bindSite(wire, key, {n:target, floating:true});
        }
        wire.removeAttribute("data-desk-bend");
        if (wire.localName === "polyline" && !isElbow(wire)) writeVertices(wire, pair);
        else writeEnds(wire, ...pair);
    }
    editDone();
};
function wireVertices(n){
    return n.localName==="polyline"?Array.from(n.points,p=>point(p.x,p.y)):ends(n);
}
function writeVertices(n,vertices){
    setChangedAttribute(n,"points",vertices.map(p=>round(p.x)+","+round(p.y)).join(" "));
}
function bendLine(n,vertices){
    const wire=n.ownerDocument.createElementNS(ns,"polyline");
    for(const attr of n.attributes){
        if(!["x1","y1","x2","y2"].includes(attr.name))wire.setAttributeNS(attr.namespaceURI,attr.name,attr.value);
    }
    setAttrs(wire,{fill:"none","data-desk-connector":"polyline"});
    writeVertices(wire,vertices);
    wire.append(...n.childNodes);
    n.replaceWith(wire);
    return wire;
}
function previewBentLine(n,v,vertices){
    const properties=["stroke","stroke-width","stroke-opacity","stroke-dasharray","stroke-dashoffset","stroke-linecap",
        "stroke-linejoin","stroke-miterlimit","marker-start","marker-mid","marker-end","opacity","vector-effect","transform",
        "transform-origin","transform-box","visibility","paint-order","filter","clip-path","mask"];
    const css=frame.contentWindow.getComputedStyle(v);
    const values=properties.map(name=>[name,css.getPropertyValue(name)]);
    const wire=bendLine(v,vertices);
    const bentCSS=frame.contentWindow.getComputedStyle(wire);
    // Imported SVGs can style line and polyline elements differently.
    const changed=values.filter(([name,value])=>value && value!==bentCSS.getPropertyValue(name));
    for(const [name,value] of changed)wire.style.setProperty(name,value);
    if(bentCSS.fill!=="none")wire.style.setProperty("fill","none","important");
    preview.set(n,wire);original.set(wire,n);
}
function writeEnds(n,a,b){
    if(n.localName==="line")setAttrs(n,{x1:round(a.x),y1:round(a.y),x2:round(b.x),y2:round(b.y)});
    else if(n.localName==="polyline" && !isElbow(n)){
        writeVertices(n,[a,...wireVertices(n).slice(1,-1),b]);
    }else{
        const mid=n.hasAttribute("data-desk-bend")?Number(n.getAttribute("data-desk-bend")):(a.x+b.x)/2;
        if(isElbow(n))writeVertices(n,[a,point(mid,a.y),point(mid,b.y),b]);
        else setAttrs(n,{"data-desk-ends":[a.x,a.y,b.x,b.y].map(round).join(" "),d:"M "+[a.x,a.y].map(round).join(" ")+" C "+[mid,a.y,mid,b.y,b.x,b.y].map(round).join(" ")});
    }
}
function bindSite(n,key,site){
    const attr="data-desk-"+key;
    if(site){n.setAttribute(attr,ensureID(site.n));n.setAttribute(attr+"-port",site.floating?"auto":site.side);}
    else{n.removeAttribute(attr);n.removeAttribute(attr+"-port");}
    if(Number.isFinite(site?.offset))n.setAttribute(attr+"-offset",site.offset.toFixed(8));
    else n.removeAttribute(attr+"-offset");
}
// Try orthogonal detours around nearby boxes. A user-positioned bend always wins.
function routeElbow(n,pair,m,sites,geometry) {
    if(n.hasAttribute("data-desk-bend") || !sites.some(Boolean))return null;
    const [a,b]=pair, inv=m.inverse(),root=(geometry.rootMatrix ??= art.getScreenCTM());
    const gap=Math.min(baseBox.width,baseBox.height)*.018*Math.hypot(root.a,root.b)/Math.max(.0001,Math.hypot(m.a,m.b));
    const ends=pair.map((p,i)=>{
        const s=sites[i];
        if(!s)return pair[i];
        const center=boxCenter(geometry.bounds(s.n)).matrixTransform(inv);
        let dx=pair[i].x-center.x,dy=pair[i].y-center.y;
        if(s.edge){
            const u=s.edge.a.matrixTransform(inv),v=s.edge.b.matrixTransform(inv);
            const nx=u.y-v.y,ny=v.x-u.x,sign=nx*dx+ny*dy<0?-1:1;
            if(nx || ny){dx=nx*sign;dy=ny*sign;}
        }
        return Math.abs(dx)>Math.abs(dy)?point(pair[i].x+Math.sign(dx)*gap,pair[i].y):point(pair[i].x,pair[i].y+Math.sign(dy)*gap);
    });
    const [start,end]=ends, corridor=rectBetween(start,end),walls=[];
    const display=new Map();
    const obstacles=(geometry.obstacles ??= objects().filter(obj=>obj.matches("rect,ellipse,circle,polygon,image,path,use") &&
        !obj.closest(containerSelector) && !isLine(obj) && visibleOnCanvas(obj,display))
        .map(obj=>({obj,r:geometry.bounds(obj)})).filter(({r})=>r.width && r.height));
    const margin=gap*(geometry.final?10:4);
    for(const {obj,r} of obstacles){
        // Project the screen rectangle onto the connector's axes without allocating four points.
        const minX=inv.a*(inv.a<0?r.right:r.left)+inv.c*(inv.c<0?r.bottom:r.top)+inv.e-gap;
        const maxX=minX+Math.abs(inv.a)*r.width+Math.abs(inv.c)*r.height+2*gap;
        if(maxX<=corridor.x-margin || minX>=corridor.right+margin)continue;
        const minY=inv.b*(inv.b<0?r.right:r.left)+inv.d*(inv.d<0?r.bottom:r.top)+inv.f-gap;
        const maxY=minY+Math.abs(inv.b)*r.width+Math.abs(inv.d)*r.height+2*gap;
        if(maxY<=corridor.y-margin || minY>=corridor.bottom+margin)continue;
        const terminal=sites.some(s=>s && (s.n.contains(obj) || obj.contains(s.n)));
        const inset=terminal?gap*.5:0;
        const wall={left:minX+inset,right:maxX-inset,top:minY+inset,bottom:maxY-inset,terminal};
        if([start,end].some(p=>p.x>wall.left && p.x<wall.right && p.y>wall.top && p.y<wall.bottom))continue;
        walls.push(wall);
    }
    if(walls.length>48){
        const proximity=r=>r.terminal?-1:Math.max(0,corridor.x-r.right,r.left-corridor.right,corridor.y-r.bottom,r.top-corridor.bottom);
        walls.sort((a,b)=>proximity(a)-proximity(b));
        walls.length=48;
    }
    const xs=[(start.x+end.x)/2,...walls.flatMap(r=>[r.left,r.right])],ys=[(start.y+end.y)/2,...walls.flatMap(r=>[r.top,r.bottom])];
    const distance=(p,q)=>Math.abs(q.x-p.x)+Math.abs(q.y-p.y);
    const minimum=distance(a,start)+distance(start,end)+distance(end,b);
    let best=null, cost=Infinity;
    function test(corners){
        const pts=[a,start,...corners,end,b];let score=0;
        for(let i=1;i<pts.length;i++){
            const p=pts[i-1],q=pts[i];
            score+=distance(p,q);
            if(score>=cost)return;
            for(const r of walls){
                if(r.terminal && (i===1 || i===pts.length-1))continue;
                if(Math.max(p.x,q.x)>r.left && Math.min(p.x,q.x)<r.right && Math.max(p.y,q.y)>r.top && Math.min(p.y,q.y)<r.bottom)score+=1e7;
            }
            if(score>=cost)return;
        }
        if(score<cost){cost=score;best=pts;}
    }
    for(const x of xs){
        test([point(x,start.y),point(x,end.y)]);
        if(cost<=minimum+1e-8)break;
    }
    if(cost>minimum+1e-8)for(const y of ys){
        test([point(start.x,y),point(end.x,y)]);
        if(cost<=minimum+1e-8)break;
    }
    if(geometry.final && walls.length && cost>minimum+1e-8){
        const routed=obstacleRoute(start,end,walls,gap);
        if(routed)best=[a,...routed,b];
    }
    return best.map(p=>round(p.x)+","+round(p.y)).join(" ");
}
let connectionIndex=null;
function indexConnections(){
    const attached=new Map(), elbows=[], labels=new Map(), orphanLabels=[];
    const subtree=new Map(), targets=new Map();
    function add(index,node,wire){
        if(!index.has(node))index.set(node,new Set());
        index.get(node).add(wire);
    }
    function trackSubtree(node,wire){
        for(let p=node;p && p!==model.documentElement;p=p.parentElement)add(subtree,p,wire);
    }
    for(const n of model.documentElement.querySelectorAll("[data-desk-start],[data-desk-end]")){
        const sites=["start","end"].map(key=>{
            const id=n.getAttribute("data-desk-"+key);
            const target=id && model.getElementById(id);
            if(target){trackSubtree(target,n);add(targets,target,n);}
            return {key,id,target};
        });
        attached.set(n,sites);
        trackSubtree(n,n);
        if(isElbow(n) && !n.hasAttribute("data-desk-bend"))elbows.push(n);
    }
    for(const label of model.documentElement.querySelectorAll("text[data-desk-label-for]")){
        const wire=model.getElementById(label.getAttribute("data-desk-label-for"));
        if(!wire){orphanLabels.push(label);continue;}
        if(!labels.has(wire))labels.set(wire,[]);
        labels.get(wire).push(label);
        trackSubtree(label,wire);trackSubtree(wire,wire);
    }
    return {attached,elbows,labels,orphanLabels,subtree,targets};
}
function affectedConnections(nodes){
    const {subtree,targets}=connectionIndex ??= indexConnections(), affected=new Set();
    function include(wires){if(wires)for(const wire of wires)affected.add(wire);}
    for(const n of nodes){
        include(subtree.get(n));
        // Moving a child can change the port position of its containing group.
        for(let p=n.parentElement;p;p=p.parentElement)include(targets.get(p));
    }
    return affected;
}
const wireLabelPositionKey="data-desk-label-position";
function labelWire(label){
    const id=label?.getAttribute("data-desk-label-for");
    const wire=id && model.getElementById(id);
    return wire && isLine(wire)?wire:null;
}
function wireLabelPosition(label){
    const value=Number(label.getAttribute(wireLabelPositionKey) ?? .5);
    return Number.isFinite(value)?Math.max(0,Math.min(1,value)):.5;
}
function setWireLabelPosition(label,fraction){
    setChangedAttribute(label,wireLabelPositionKey,round(Math.max(0,Math.min(1,fraction))));
    if(label.getAttribute("dy")==="-0.35em"){
        label.removeAttribute("dy");
        label.setAttribute("dominant-baseline","central");
    }
}
function wireLabelTrack(wire){
    const v=preview.get(wire),m=v?.getScreenCTM(),length=v?.getTotalLength();
    if(!m || !length)return null;
    let positions;
    if(v.matches("line,polyline"))positions=wireVertices(v);
    else{
        const count=Math.max(24,Math.min(160,Math.ceil(length*Math.max(Math.hypot(m.a,m.b),Math.hypot(m.c,m.d))/8)));
        positions=Array.from({length:count+1},(_,i)=>v.getPointAtLength(length*i/count));
    }
    let travelled=0;
    const vertices=positions.map((p,i)=>{
        if(i)travelled+=Math.hypot(p.x-positions[i-1].x,p.y-positions[i-1].y);
        return {p:point(p.x,p.y).matrixTransform(m),fraction:v.localName==="path"?i/(positions.length-1):travelled/length};
    });
    function nearest(pointOnScreen){
        let best=Infinity,fraction=0;
        for(let i=1;i<vertices.length;i++){
            const a=vertices[i-1],b=vertices[i],dx=b.p.x-a.p.x,dy=b.p.y-a.p.y;
            const span=dx*dx+dy*dy;
            if(!span)continue;
            const ratio=Math.max(0,Math.min(1,((pointOnScreen.x-a.p.x)*dx+(pointOnScreen.y-a.p.y)*dy)/span));
            const distance=Math.hypot(pointOnScreen.x-a.p.x-ratio*dx,pointOnScreen.y-a.p.y-ratio*dy);
            if(distance<best){best=distance;fraction=a.fraction+ratio*(b.fraction-a.fraction);}
        }
        return fraction;
    }
    return {nearest,anchor:fraction=>v.getPointAtLength(length*fraction).matrixTransform(m)};
}
const wireMaskKey="data-desk-label-mask";
function clearWireLabelMask(wire){
    const id=wire.getAttribute(wireMaskKey);
    if(!id)return;
    if(wire.getAttribute("mask")==="url(#"+id+")")wire.removeAttribute("mask");
    wire.removeAttribute(wireMaskKey);
}
function writeWireLabelMask(wire,id,area,holes){
    const doc=wire.ownerDocument,root=wire.ownerSVGElement;
    let mask=doc.getElementById(id);
    if(!mask){
        let defs=root.querySelector(":scope > defs");
        if(!defs){defs=doc.createElementNS(ns,"defs");root.prepend(defs);}
        mask=doc.createElementNS(ns,"mask");
        setAttrs(mask,{id,"data-desk-label-cutout":"1",maskUnits:"userSpaceOnUse",maskContentUnits:"userSpaceOnUse","mask-type":"luminance"});
        defs.append(mask);
    }
    setAttrs(mask,area);
    const rectangles=[{...area,fill:"#fff"},...holes];
    while(mask.children.length>rectangles.length)mask.lastElementChild.remove();
    rectangles.forEach((attrs,i)=>{
        let rect=mask.children[i];
        if(!rect){rect=doc.createElementNS(ns,"rect");mask.append(rect);}
        setAttrs(rect,attrs);
    });
    setAttrs(wire,{[wireMaskKey]:id,mask:"url(#"+id+")"});
}
function syncWireLabelMask(wire,labels,write){
    const v=preview.get(wire),m=v?.getScreenCTM();
    if(!m || Math.abs(m.a*m.d-m.b*m.c)<1e-10)return;
    const existing=v.getAttribute(wireMaskKey);
    // Keep authored masks on imported artwork in place.
    const css=frame.contentWindow.getComputedStyle(v);
    if(!existing && ((v.hasAttribute("mask") && v.getAttribute("mask")!=="none") || !["","none"].includes(css.getPropertyValue("mask-image"))))return;
    const inverse=m.inverse(),holes=[];
    for(const label of labels){
        const text=preview.get(label),transform=text?.getScreenCTM();
        if(!transform || !label.textContent.trim() || !visibleOnCanvas(label))continue;
        const box=text.getBBox(),pad=parseFloat(frame.contentWindow.getComputedStyle(text).fontSize)*.14 || 1;
        const relative=matrix(inverse.multiply(transform)).toString();
        holes.push({x:round(box.x-pad),y:round(box.y-pad),width:round(box.width+2*pad),height:round(box.height+2*pad),transform:relative,fill:"#000"});
    }
    if(!holes.length){
        clearWireLabelMask(v);if(write)clearWireLabelMask(wire);
        if(existing)frame.contentDocument.getElementById(existing)?.remove();
        if(write && existing)model.getElementById(existing)?.remove();
        return;
    }
    const box=v.getBBox(),stroke=parseFloat(css.strokeWidth) || 1;
    const markerMargin=Math.max(...arrowEnds.map(side=>{
        const {definition,width}=arrowAt(wire,side);
        if(!definition)return 0;
        return Math.max(width,parseFloat(definition.getAttribute("markerHeight")) || width)*
            (definition.getAttribute("markerUnits")==="userSpaceOnUse"?1:stroke)*2;
    }));
    const pad=Math.max(4,stroke*4,markerMargin);
    const area={x:round(box.x-pad),y:round(box.y-pad),width:round(box.width+pad*2),height:round(box.height+pad*2)};
    const id=existing || uid();
    writeWireLabelMask(v,id,area,holes);
    if(write)writeWireLabelMask(wire,id,area,holes);
}
function discardUnusedWireMasks(){
    for(const doc of [model,frame.contentDocument]){
        const refs=new Set([...doc.querySelectorAll("["+wireMaskKey+"]")].map(wire=>wire.getAttribute(wireMaskKey)));
        for(const mask of doc.querySelectorAll("mask[data-desk-label-cutout]"))if(!refs.has(mask.id))mask.remove();
    }
}
function updateConnections(write, affected){
    if(!art)return;
    const {attached,elbows,labels,orphanLabels}=connectionIndex ??= indexConnections();
    const wires=affected?(write?new Set([...affected,...elbows]):affected):attached.keys();
    const boxes=new Map(), portsByTarget=new Map(),edgesByTarget=new Map(),updates=[];
    const geometry={final:write,bounds(n){
        if(!boxes.has(n))boxes.set(n,bounds(n));
        return boxes.get(n);
    }};
    // Read the layout of all affected endpoints before writing any connector geometry.
    for(const n of wires){
        const links=attached.get(n);if(!links)continue;
        const v=preview.get(n), pair=v && ends(v),m=v?.getScreenCTM();
        if(!pair || !m || Math.abs(m.a*m.d-m.b*m.c)<1e-10)continue;
        const sites=[], inv=m.inverse();
        for(const [i,{id,key,target}] of links.entries()){
            if(!id)continue;
            if(!target){if(write)bindSite(n,key,null);continue;}
            if(!portsByTarget.has(target))portsByTarget.set(target,portPoints(target));
            const port=n.getAttribute("data-desk-"+key+"-port"),choices=portsByTarget.get(target);
            const offset=n.getAttribute("data-desk-"+key+"-offset");
            let site;
            if(port==="auto"){
                const other=links[1-i].target;
                const opposite=other?boxCenter(geometry.bounds(other)):pair[1-i].matrixTransform(m);
                let closest=Infinity;
                for(const choice of choices){
                    const distance=Math.hypot(choice.p.x-opposite.x,choice.p.y-opposite.y);
                    if(distance<closest){site=choice;closest=distance;}
                }
            }else{
                if(offset!==null && Number.isFinite(Number(offset)) && Number(offset)>=0 && Number(offset)<=1){
                    if(!edgesByTarget.has(target))edgesByTarget.set(target,portEdges(target));
                    const edge=edgesByTarget.get(target).find(e=>e.side===port);
                    if(edge)site=siteAt(edge,Number(offset));
                }
                site ??= choices.find(s=>s.side===port);
            }
            if(site){sites[i]=site;pair[i]=site.p.matrixTransform(inv);}
        }
        const route=isElbow(n)?routeElbow(n,pair,m,sites,geometry):null;
        updates.push({n,v,pair,route});
    }
    for(const {n,v,pair,route} of updates){
        if(route){setChangedAttribute(v,"points",route);if(write)setChangedAttribute(n,"points",route);}
        else{writeEnds(v,...pair);if(write)writeEnds(n,...pair);}
    }
    if(affected){
        for(const wire of wires)syncArrowShaft(wire,write);
    }else syncArrowShafts(write);
    const labelPositions=[];
    const labelWires=affected?(write?wires:affected):new Set([...labels.keys(),...model.querySelectorAll("["+wireMaskKey+"]")]);
    for(const n of labelWires){
        const items=labels.get(n),lv=preview.get(n);
        if(!items || typeof lv?.getTotalLength!=="function")continue;
        const m=lv.getScreenCTM();if(!m)continue;
        const length=lv.getTotalLength();
        for(const t of items){
            // Ungrouping can transfer a former parent transform onto the label itself.
            const tv=preview.get(t),labelMatrix=tv?.getScreenCTM();
            if(!labelMatrix || Math.abs(labelMatrix.a*labelMatrix.d-labelMatrix.b*labelMatrix.c)<1e-10)continue;
            const anchor=lv.getPointAtLength(length*wireLabelPosition(tv)).matrixTransform(m);
            const {x,y}=anchor.matrixTransform(labelMatrix.inverse());
            labelPositions.push({t,tv,attrs:{x:round(x),y:round(y)}});
        }
    }
    for(const {t,tv,attrs} of labelPositions){
        setAttrs(tv,attrs);positionLines(tv);
        if(write){setAttrs(t,attrs);positionLines(t);}
        syncLabelBackground(t,write);
    }
    for(const wire of labelWires){
        const items=labels.get(wire) || [];
        if(items.length || wire.hasAttribute(wireMaskKey))syncWireLabelMask(wire,items,write);
    }
    if(write && !affected){
        for(const label of orphanLabels)label.removeAttribute("data-desk-label-for");
        discardUnusedWireMasks();
    }
}
function endpointHandles(){
    const box=$("selection"),overlay=$("endpoints");if(!overlay)return;
    const n=selected.length===1&&!labelEdit?selected[0]:null,v=n && preview.get(n),pair=v && ends(v);
    overlay.replaceChildren();box.querySelectorAll(".handle").forEach(h=>h.hidden=!!pair);
    if(!pair)return;
    const m=v.getScreenCTM();if(!m)return;
    function handle(p,key,title,index){
        const h=document.createElement("button");h.type="button";h.className="handle port-handle";h.tabIndex=-1;
        h.dataset.end=key;if(index!==undefined)h.dataset.index=index;
        h.title=title;h.setAttribute("aria-label",title);
        h.style.left=p.x+"px";h.style.top=p.y+"px";overlay.append(h);
    }
    if(v.localName==="line" || v.localName==="polyline" && !isElbow(v)){
        const vertices=wireVertices(v).map(p=>p.matrixTransform(m));
        for(let i=1;i<vertices.length;i++){
            const a=vertices[i-1],b=vertices[i];
            if(Math.hypot(b.x-a.x,b.y-a.y)>12)handle(boxCenter(rectBetween(a,b)),"segment","拖动添加折点（⌘ 暂停吸附）",i);
        }
        for(let i=1;i<vertices.length-1;i++)handle(vertices[i],"vertex","拖动调整折点（⌘ 暂停吸附）",i);
    }else{
        const mid=v.hasAttribute("data-desk-bend")?Number(v.getAttribute("data-desk-bend")):(pair[0].x+pair[1].x)/2;
        handle(point(mid,(pair[0].y+pair[1].y)/2).matrixTransform(m),"bend","调整折点或曲率");
    }
    const endpointTitle="沿框边拖动端点（⌘ 暂停吸附）";
    handle(pair[0].matrixTransform(m),"start",endpointTitle);
    handle(pair[1].matrixTransform(m),"end",endpointTitle);
}
function showSite(site){
    const host=$("sites");host.replaceChildren();if(!site)return;
    for(const item of site.edge?[site]:portPoints(site.n)){
        const el=document.createElement("i");el.className="port"+(site.side===item.side?" hot":"");
        el.style.left=item.p.x+"px";el.style.top=item.p.y+"px";host.append(el);
    }
}
function guideLine(a,b,kind) {
    const ghost=$("wire"),path=$("wirePath");ghost.removeAttribute("hidden");
    const mid=(a.x+b.x)/2;
    path.setAttribute("d","M"+a.x+" "+a.y+(kind==="elbow"?" H"+mid+" V"+b.y+" H"+b.x:
        kind==="curve"?" C"+mid+" "+a.y+" "+mid+" "+b.y+" "+b.x+" "+b.y:" L"+b.x+" "+b.y));
}
