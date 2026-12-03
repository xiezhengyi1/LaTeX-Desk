const toolLabels={select:"选择",rect:"矩形",roundrect:"圆角矩形",ellipse:"椭圆",diamond:"判断",triangle:"三角形",hexagon:"六边形",process:"子流程",database:"数据库",note:"便签",line:"直线",arrow:"连接箭头",elbow:"肘形箭头",curve:"曲线箭头",text:"文本框"};
const connectorKinds=["arrow","elbow","curve"];
function uid(){return "desk-"+Array.from(crypto.getRandomValues(new Uint32Array(4)),n=>n.toString(16)).join("-");}
function ensureID(n){if(!n.id)n.id=uid();return n.id;}
function marker(color) {
    const root=model.documentElement;
    let entry=[...root.querySelectorAll("marker[data-desk-color]")].find(n=>n.getAttribute("data-desk-color")===color);
    if(!entry){
        let defs=root.querySelector(":scope > defs");
        if(!defs){defs=shape("defs");root.prepend(defs);}
        entry=shape("marker",{id:uid(),"data-desk-color":color,viewBox:"0 0 10 10",refX:9,refY:5,markerWidth:6,markerHeight:6,orient:"auto-start-reverse"});
        entry.append(shape("path",{d:"M 0 0 L 10 5 L 0 10 z",fill:color}));defs.append(entry);
    }
    return "url(#"+entry.id+")";
}
function createShape(kind,a,b) {
    const r=rectBetween(a,b), {x,y,width:w,height:h}=r, cx=x+w/2,cy=y+h/2;
    const unit=Math.min(baseBox.width,baseBox.height)/280;
    const group=()=>setAttrs(shape("g"),{"data-desk-group":"1","data-desk-name":toolLabels[kind]});
    const polygon=points=>shape("polygon",{points:points.map(([x,y])=>round(x)+","+round(y)).join(" ")});
    let n;
    switch(kind){
    case "rect": case "roundrect": n=shape("rect",{x,y,width:w,height:h,rx:kind==="rect"?0:Math.min(w,h)*.2});break;
    case "ellipse":n=shape("ellipse",{cx,cy,rx:w/2,ry:h/2});break;
    case "diamond":n=polygon([[cx,y],[x+w,cy],[cx,y+h],[x,cy]]);break;
    case "triangle":n=polygon([[cx,y],[x+w,y+h],[x,y+h]]);break;
    case "hexagon":n=polygon([[x+w*.2,y],[x+w*.8,y],[x+w,cy],[x+w*.8,y+h],[x+w*.2,y+h],[x,cy]]);break;
    case "process":
        n=group();n.append(shape("rect",{x,y,width:w,height:h}),shape("path",{fill:"none",d:"M"+(x+w*.12)+" "+y+"v"+h+" M"+(x+w*.88)+" "+y+"v"+h}));break;
    case "database":{
        const ry=h*.13;n=group();n.append(shape("path",{d:"M"+x+" "+(y+ry)+"a"+w/2+" "+ry+" 0 0 1 "+w+" 0v"+(h-2*ry)+"a"+w/2+" "+ry+" 0 0 1 "+(-w)+" 0z"}),
            shape("ellipse",{cx,cy:y+ry,rx:w/2,ry}));break;}
    case "note":n=polygon([[x,y],[x+w*.8,y],[x+w,y+h*.24],[x+w,y+h],[x,y+h]]);break;
    case "line":case "arrow":case "elbow":case "curve":
        n=shape(kind==="elbow"?"polyline":kind==="curve"?"path":"line"); writeEnds(n,a,b);
        if(kind!=="line"){n.setAttribute("data-desk-connector",kind);n.setAttribute("marker-end",marker("#454545"));}
        break;
    case "text": n=shape("text",{x:a.x,y:a.y,"font-size":Math.max(unit*10,.5),"font-family":"Helvetica, sans-serif",fill:"#242424"});n.textContent="文字";return n;
    }
    return setAttrs(n,{fill:kind==="line" || connectorKinds.includes(kind)?"none":"#eeeeee",stroke:"#454545","stroke-width":round(unit),"stroke-linejoin":"round"});
}
function duplicateIDs(nodes) {
    const mapping=new Map(),all=nodes.flatMap(n=>[n,...n.querySelectorAll("*")]);
    for(const n of all) if(n.id){const id=uid();mapping.set(n.id,id);n.id=id;}
    for(const n of all) for(const a of [...n.attributes]){
        if(a.localName==="id")continue;
        let v=a.value.replace(/url\((['"]?)#([^)'"]+)\1\)/g,(whole,q,id)=>mapping.has(id)?"url(#"+mapping.get(id)+")":whole);
        if(a.localName==="href" && v[0]==="#" && mapping.has(v.slice(1)))v="#"+mapping.get(v.slice(1));
        if(["data-desk-start","data-desk-end","data-desk-label-for"].includes(a.name)){
            if(!mapping.has(v)){n.removeAttribute(a.name);continue;} v=mapping.get(v);
        }
        if(v!==a.value)n.setAttributeNS(a.namespaceURI,a.name,v);
    }
}
function duplicate(offset=true) {
    const clones=selected.map(n=>n.cloneNode(true));duplicateIDs(clones);
    clones.forEach((clone,i)=>{const n=selected[i];n.after(clone);});
    selected=clones;paint();
    if(offset) for(const n of selected){const s=transformState(n);if(s)transform(s,translate(12,12),true);}
}
function sharedDefinitions(){
    return [...model.documentElement.querySelectorAll("defs")]
        .filter(d=>!d.parentElement.closest("defs")).flatMap(d=>[...d.children]);
}
function clipboardSVG() {
    if(!selected.length)return "";
    const fragment=shape("svg",{"data-desk-fragment":"1"});
    const defs=shape("defs");
    for(const child of sharedDefinitions())defs.append(child.cloneNode(true));
    if(defs.children.length)fragment.append(defs);
    const order=[...selected].sort((a,b)=>a.compareDocumentPosition(b)&Node.DOCUMENT_POSITION_FOLLOWING?-1:1);
    for(const n of order){
        const clone=n.cloneNode(true);
        const m=matrix(art.getScreenCTM()).inverse().multiply(matrix(preview.get(n).getScreenCTM()));
        clone.setAttribute("transform",m.toString());fragment.append(clone);
    }
    return new XMLSerializer().serializeToString(fragment);
}
function pasteSVG(value) {
    if(!art || raw || !value)return;
    const doc=new DOMParser().parseFromString(value,"image/svg+xml");
    if(doc.documentElement.localName!=="svg" || doc.querySelector("parsererror"))return;
    // A Desk fragment carries the full definition set for cross-document paste.
    // Reuse the destination set only when every definition still matches in order.
    const defs=doc.documentElement.firstElementChild;
    if(doc.documentElement.getAttribute("data-desk-fragment")==="1" && defs?.localName==="defs"){
        const local=sharedDefinitions(),incoming=[...defs.children];
        if(local.length===incoming.length && incoming.every((n,i)=>n.isEqualNode(local[i])))defs.remove();
    }
    const nodes=[...doc.documentElement.children].map(n=>model.importNode(n,true));
    duplicateIDs(nodes);
    selected=[];
    for(const n of nodes){
        if(!n.matches(tags+",defs,style"))continue;
        model.documentElement.append(n); if(n.matches(tags))selected.push(n);
    }
    if(selected.length){paint();for(const n of selected){const s=transformState(n);if(s)transform(s,translate(12,12),true);}editDone();}
}
function sameParent(){return selected.length && selected.every(n=>n.parentNode===selected[0].parentNode);}
function groupSelection(){
    const parent=selected[0].parentNode,order=[...parent.children].filter(n=>selected.includes(n));
    const group=shape("g",{"data-desk-group":"1"});
    if(order[0].matches(frameShapes) && order.slice(1).some(n=>n.matches("text") || n.querySelector("text")) &&
        enclosedObjects(order[0],new Set(order.slice(1))).length===order.length-1)group.setAttribute("data-desk-resize","frame");
    order.at(-1).after(group);group.append(...order);selected=[group];
}
function ungroup(){
    const g=selected[0], parent=g.parentNode,children=[...g.children].filter(n=>n.matches(tags));
    // Keep a wrapper if the imported group carries styles, clipping, or a referenced identity.
    // Editable children retain their appearance and definitions inside that wrapper.
    const carriesContext=[...g.attributes].some(a=>!["data-desk-group","data-desk-name","data-desk-resize","transform"].includes(a.name));
    if(carriesContext){g.removeAttribute("data-desk-group");g.setAttribute("data-desk-ungrouped","1");}
    else {
        const t=g.getAttribute("transform");
        if(t)for(const child of children)child.setAttribute("transform",t+" "+(child.getAttribute("transform") || ""));
        for(const n of [...g.childNodes])parent.insertBefore(n,g);g.remove();
    }
    selected=children;
}
function reorder(kind) {
    for(const p of new Set(selected.map(n=>n.parentElement))){
        const all=[...p.children], nodes=all.filter(n=>selected.includes(n));
        if(kind==="front")p.append(...nodes);
        else if(kind==="back"){const first=all.find(n=>n.matches(tags));if(first)first.before(...nodes);}
        else if(kind==="forward"){for(const n of nodes.reverse()) if(n.nextElementSibling && !selected.includes(n.nextElementSibling))n.nextElementSibling.after(n);}
        else {for(const n of nodes)if(n.previousElementSibling?.matches(tags) && !selected.includes(n.previousElementSibling))n.previousElementSibling.before(n);}
    }
}
function align(key) {
    const rects=selected.map(bounds),box=union(rects),axis=["left","center","right","spaceX"].includes(key)?"x":"y",size=axis==="x"?"width":"height";
    function shift(n,by){const s=transformState(n);if(s)transform(s,translate(axis==="x"?by:0,axis==="y"?by:0),true);}
    if(key.startsWith("space")){
        const sorted=selected.map((n,i)=>({n,r:rects[i]})).sort((a,b)=>a.r[axis]-b.r[axis]);
        const gap=(box[size]-rects.reduce((v,r)=>v+r[size],0))/(sorted.length-1);
        let pos=sorted[0].r[axis];for(const {n,r} of sorted){shift(n,pos-r[axis]);pos+=gap+r[size];}
    }else{
        const target=selected.length===1?paperBounds():box;
        const factor=["center","middle"].includes(key)?.5:["bottom","right"].includes(key)?1:0;
        selected.forEach((n,i)=>shift(n,target[axis]+target[size]*factor-(rects[i][axis]+rects[i][size]*factor)));
    }
}
function paperBounds(){
    const m=art.getScreenCTM(),a=point(baseBox.x,baseBox.y).matrixTransform(m),b=point(baseBox.right,baseBox.bottom).matrixTransform(m);
    return rectBetween(a,b);
}
function around(c,action){return translate(c.x,c.y).multiply(action).translate(-c.x,-c.y);}
function styleTargets(n,key) {
    if(["font-size","font-weight","font-style","font-family"].includes(key)){
        return n.matches("text,tspan")?[n]:[...n.querySelectorAll("text")];
    }
    if(n.localName!=="g")return [n];
    const shapes=[...n.querySelectorAll("rect,circle,ellipse,line,path,polyline,polygon,use")]
        .filter(el=>!el.closest(resources) && !locked(el));
    return shapes.length?shapes:[n];
}
function setStyle(n,key,value) {
    for(const item of styleTargets(n,key)){
        item.style.setProperty(key,value);
        if(key==="stroke" && item.hasAttribute("data-desk-connector"))
            for(const side of ["start","end"])if(item.getAttribute("marker-"+side)?.startsWith("url("))item.setAttribute("marker-"+side,marker(value));
    }
}
function styleSelected(key,value) {
    for(const n of selected)setStyle(n,key,value);
    if(selected.length)editDone();
}
const alignKeys=["left","center","right","top","middle","bottom","spaceX","spaceY"];
const arrangeNames={group:"组合",ungroup:"取消组合",front:"置于顶层",forward:"上移一层",backward:"下移一层",back:"置于底层",left:"左对齐",center:"水平居中",right:"右对齐",top:"顶端对齐",middle:"垂直居中",bottom:"底端对齐",spaceX:"横向等距",spaceY:"纵向等距",flipX:"水平翻转",flipY:"垂直翻转",rotate:"旋转 90°"};
const editNames={duplicate:"制作副本",copy:"复制",cut:"剪切",paste:"粘贴",remove:"删除",lock:"锁定"};
function cloneConnected(side) {
    if(selected.length!==1 || !linkable(selected[0]))return;
    const node=selected[0],r=bounds(node),horizontal=side==="e" || side==="w";
    const offset=(horizontal?r.width:r.height)+Math.max(24,Math.min(r.width,r.height)*.6);
    duplicate(false);
    const copy=selected[0],s=transformState(copy);
    if(!s)return;
    transform(s,translate(horizontal?(side==="w"?-offset:offset):0,horizontal?0:(side==="n"?-offset:offset)),true);
    const origin=point(0,0),line=createShape("arrow",origin,origin);
    bindSite(line,"start",{n:node,side});bindSite(line,"end",{n:copy,side:({e:"w",w:"e",s:"n",n:"s"})[side]});
    model.documentElement.append(line);editDone();
}
function matchSize(key) {
    const first=bounds(selected[0]);
    for(const n of selected.slice(1)){
        const r=bounds(n);
        const scale=new DOMMatrix().scale(key==="height" || !r.width?1:first.width/r.width,key==="width" || !r.height?1:first.height/r.height);
        for(const state of resizeStates([n]))transform(state,around(boxCenter(r),scale),true);
    }
    editDone();
}
function replaceOutline(kind){
    if(selected.length!==1)return;
    const object=selected[0],old=object.matches("rect,circle,ellipse,polygon")?object:
        (object.matches('g[data-desk-group="1"]')?[...object.children].find(n=>n.matches("rect,circle,ellipse,polygon")):null);
    if(!old)return;
    const box=preview.get(old).getBBox(),node=createShape(kind,point(box.x,box.y),point(box.x+box.width,box.y+box.height));
    const geometry=new Set(["x","y","width","height","cx","cy","rx","ry","r","points"]);
    for(const a of old.attributes)if(!geometry.has(a.localName))node.setAttributeNS(a.namespaceURI,a.name,a.value);
    for(const c of [...old.childNodes])node.append(c);
    old.replaceWith(node);selected=[object===old?node:object];editDone();
}
function enabled(action){
    if(!art)return false;
    if(action==="paste")return true;
    if(action==="group")return selected.length>=2 && sameParent();
    if(action==="ungroup")return selected.length===1 && selected[0].localName==="g" && !selected[0].hasAttribute("data-desk-ungrouped");
    if(action.startsWith("space"))return selected.length>=3;
    return selected.length>0;
}
function runAction(action){
    if(!enabled(action))return;
    if(action==="paste"){post({kind:"pasteArtwork"});return;}
    if(action==="copy" || action==="cut"){
        post({kind:"copyArtwork",source:clipboardSVG()}); if(action==="copy")return;
    }
    if(action==="cut" || action==="remove"){selected.forEach(n=>n.remove());selected=[];}
    else if(action==="duplicate")duplicate();
    else if(action==="group")groupSelection();
    else if(action==="ungroup")ungroup();
    else if(["front","forward","backward","back"].includes(action))reorder(action);
    else if(alignKeys.includes(action))align(action);
    else if(action==="lock"){selected.forEach(n=>n.setAttribute("data-desk-locked","1"));selected=[];}
    else if(["rotate","flipX","flipY"].includes(action)){
        const center=boxCenter(union(selected.map(bounds)));
        const local=action==="rotate"?new DOMMatrix().rotate(90):new DOMMatrix().scale(action==="flipX"?-1:1,action==="flipY"?-1:1);
        for(const n of selected){const state=transformState(n);if(state)transform(state,around(center,local),true);}
    }
    editDone();
}
