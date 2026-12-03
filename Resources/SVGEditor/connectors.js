const ports={n:[.5,0],e:[1,.5],s:[.5,1],w:[0,.5]};
function portPoints(n){
    const v=preview.get(n);if(!v || !v.getClientRects().length)return [];
    const m=v.getScreenCTM(),b=v.getBBox();
    if(!m || (!b.width && !b.height))return [];
    return Object.entries(ports).map(([side,[x,y]])=>({n,side,p:point(b.x+x*b.width,b.y+y*b.height).matrixTransform(m)}));
}
function linkable(n){return n && !n.matches("line,polyline") && !n.hasAttribute("data-desk-connector") && !locked(n);}
let portIndex=null;
function nearestSite(p, skip){
    const direct=hitAt(p), candidates=[];
    if(linkable(direct) && direct!==skip)candidates.push(direct);
    portIndex ??= objects().filter(n=>linkable(n) && (n.localName!=="g" || n.hasAttribute("data-desk-group")))
        .map(n=>({n,b:bounds(n)}));
    for(const {n,b} of portIndex){
        if(n===direct || n===skip)continue;
        if(b.width && b.height && p.x>=b.left-12 && p.x<=b.right+12 && p.y>=b.top-12 && p.y<=b.bottom+12)candidates.push(n);
    }
    let nearest=null,best=Infinity;
    for(const n of candidates){
        for(const site of portPoints(n)){
            const diff=Math.hypot(p.x-site.p.x,p.y-site.p.y);
            if((diff<13 || n===direct) && diff<best){best=diff;nearest={...site,floating:diff>=13};}
        }
    }
    return nearest;
}
function ends(v){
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
function writeEnds(n,a,b){
    const mid=n.hasAttribute("data-desk-bend")?Number(n.getAttribute("data-desk-bend")):(a.x+b.x)/2;
    if(n.localName==="line")setAttrs(n,{x1:round(a.x),y1:round(a.y),x2:round(b.x),y2:round(b.y)});
    else if(n.localName==="polyline")n.setAttribute("points",[[a.x,a.y],[mid,a.y],[mid,b.y],[b.x,b.y]].map(p=>p.map(round).join(",")).join(" "));
    else setAttrs(n,{"data-desk-ends":[a.x,a.y,b.x,b.y].map(round).join(" "),d:"M "+[a.x,a.y].map(round).join(" ")+" C "+[mid,a.y,mid,b.y,b.x,b.y].map(round).join(" ")});
}
function bindSite(n,key,site){
    if(site){n.setAttribute("data-desk-"+key,ensureID(site.n));n.setAttribute("data-desk-"+key+"-port",site.floating?"auto":site.side);}
    else {n.removeAttribute("data-desk-"+key);n.removeAttribute("data-desk-"+key+"-port");}
}
// Try orthogonal detours around nearby boxes. A user-positioned bend always wins.
function routeElbow(n,pair,m,sites) {
    if(n.hasAttribute("data-desk-bend") || !sites.some(Boolean))return null;
    const [a,b]=pair, inv=m.inverse(),root=art.getScreenCTM();
    const gap=Math.min(baseBox.width,baseBox.height)*.018*Math.hypot(root.a,root.b)/Math.max(.0001,Math.hypot(m.a,m.b));
    const ends=pair.map((p,i)=>{
        const s=sites[i];
        if(!s)return pair[i];
        const center=boxCenter(bounds(s.n)).matrixTransform(inv),dx=pair[i].x-center.x,dy=pair[i].y-center.y;
        return Math.abs(dx)>Math.abs(dy)?point(pair[i].x+Math.sign(dx)*gap,pair[i].y):point(pair[i].x,pair[i].y+Math.sign(dy)*gap);
    });
    const [start,end]=ends, corridor=rectBetween(start,end),walls=[];
    for(const obj of objects()){
        if(!obj.matches("rect,ellipse,circle,polygon,image") || sites.some(s=>s && (s.n.contains(obj) || obj.contains(s.n))))continue;
        const r=bounds(obj);if(!r.width || !r.height)continue;
        const corners=[point(r.x,r.y),point(r.right,r.y),point(r.right,r.bottom),point(r.x,r.bottom)].map(p=>p.matrixTransform(inv));
        const x=Math.min(...corners.map(p=>p.x))-gap,y=Math.min(...corners.map(p=>p.y))-gap;
        const rr=new DOMRect(x,y,Math.max(...corners.map(p=>p.x))-x+gap,Math.max(...corners.map(p=>p.y))-y+gap);
        if(rr.right>corridor.x-gap*4 && rr.x<corridor.right+gap*4 && rr.bottom>corridor.y-gap*4 && rr.y<corridor.bottom+gap*4)walls.push(rr);
        if(walls.length===48)break;
    }
    const xs=[(start.x+end.x)/2,...walls.flatMap(r=>[r.left,r.right])],ys=[(start.y+end.y)/2,...walls.flatMap(r=>[r.top,r.bottom])];
    let best=null, cost=Infinity;
    function test(corners){
        const pts=[a,start,...corners,end,b];let score=0;
        for(let i=1;i<pts.length;i++){
            const p=pts[i-1],q=pts[i];
            score+=Math.abs(q.x-p.x)+Math.abs(q.y-p.y);
            for(const r of walls){
                if(Math.max(p.x,q.x)>r.left && Math.min(p.x,q.x)<r.right && Math.max(p.y,q.y)>r.top && Math.min(p.y,q.y)<r.bottom)score+=1e7;
            }
        }
        if(score<cost){cost=score;best=pts;}
    }
    for(const x of xs)test([point(x,start.y),point(x,end.y)]);
    for(const y of ys)test([point(start.x,y),point(end.x,y)]);
    return best.map(p=>round(p.x)+","+round(p.y)).join(" ");
}
function updateConnections(write){
    if(!art)return;
    for(const n of model.documentElement.querySelectorAll("[data-desk-start],[data-desk-end]")){
        const v=preview.get(n), pair=v && ends(v),m=v?.getScreenCTM();
        if(!pair || !m || Math.abs(m.a*m.d-m.b*m.c)<1e-10)continue;
        const sites=[];
        for(const [i,key] of ["start","end"].entries()){
            const id=n.getAttribute("data-desk-"+key);if(!id)continue;
            const target=model.getElementById(id);
            if(!target){if(write)bindSite(n,key,null);continue;}
            const port=n.getAttribute("data-desk-"+key+"-port"),choices=portPoints(target);
            const other=model.getElementById(n.getAttribute(i===0?"data-desk-end":"data-desk-start") || "");
            const opposite=other && preview.has(other)?boxCenter(bounds(other)):pair[1-i].matrixTransform(m);
            const distance=s=>Math.hypot(s.p.x-opposite.x,s.p.y-opposite.y);
            const site=port==="auto"?choices.sort((a,b)=>distance(a)-distance(b))[0]:choices.find(s=>s.side===port);
            if(site){sites[i]=site;pair[i]=site.p.matrixTransform(m.inverse());}
        }
        writeEnds(v,...pair);if(write)writeEnds(n,...pair);
        if(n.localName==="polyline"){
            const route=routeElbow(n,pair,m,sites);
            if(route){v.setAttribute("points",route);if(write)n.setAttribute("points",route);}
        }
    }
    for(const t of model.documentElement.querySelectorAll("text[data-desk-label-for]")){
        const line=model.getElementById(t.getAttribute("data-desk-label-for")),lv=preview.get(line),tv=preview.get(t);
        if(!lv || !tv){if(write)t.removeAttribute("data-desk-label-for");continue;}
        const p=lv.getPointAtLength(lv.getTotalLength()/2).matrixTransform(lv.getScreenCTM()).matrixTransform(tv.parentElement.getScreenCTM().inverse());
        const attrs={x:round(p.x),y:round(p.y)};
        setAttrs(tv,attrs);positionLines(tv);
        if(write){setAttrs(t,attrs);positionLines(t);}
    }
}
function endpointHandles(){
    const box=$("selection"),overlay=$("endpoints");if(!overlay)return;
    const n=selected.length===1?selected[0]:null,v=n && preview.get(n),pair=v && (n.localName==="line" || n.hasAttribute("data-desk-connector"))?ends(v):null;
    overlay.replaceChildren();box.querySelectorAll(".handle").forEach(h=>h.hidden=!!pair);
    if(!pair)return;
    const m=v.getScreenCTM();if(!m)return;
    const positions=pair.map(p=>p.matrixTransform(m));
    if(n.localName!=="line"){
        const mid=n.hasAttribute("data-desk-bend")?Number(n.getAttribute("data-desk-bend")):(pair[0].x+pair[1].x)/2;
        positions.push(point(mid,(pair[0].y+pair[1].y)/2).matrixTransform(m));
    }
    positions.forEach((p,i)=>{
        const h=document.createElement("button");h.className="handle port-handle";h.dataset.end=["start","end","bend"][i];
        h.title=i===2?"调整折点或曲率":"拖动端点以重接或脱开";h.style.left=p.x+"px";h.style.top=p.y+"px";overlay.append(h);
    });
}
function showSite(site){
    const host=$("sites");host.replaceChildren();if(!site)return;
    for(const item of portPoints(site.n)){
        const el=document.createElement("i");el.className="port"+(site.side===item.side?" hot":"");
        el.style.left=item.p.x+"px";el.style.top=item.p.y+"px";host.append(el);
    }
}
function guideLine(a,b,kind) {
    const ghost=$("wire"),path=$("wirePath");ghost.hidden=false;
    const mid=(a.x+b.x)/2;
    path.setAttribute("d","M"+a.x+" "+a.y+(kind==="elbow"?" H"+mid+" V"+b.y+" H"+b.x:
        kind==="curve"?" C"+mid+" "+a.y+" "+mid+" "+b.y+" "+b.x+" "+b.y:" L"+b.x+" "+b.y));
}
