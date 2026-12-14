const toolLabels={select:"选择",rect:"矩形",roundrect:"圆角矩形",ellipse:"椭圆",diamond:"判断",triangle:"三角形",hexagon:"六边形",process:"子流程",database:"数据库",note:"便签",line:"直线",arrow:"连接箭头",elbow:"肘形箭头",curve:"曲线箭头",text:"文本框"};
const connectorKinds=["line","arrow","elbow","curve"];
const basicShapes = ["rect", "roundrect", "ellipse", "diamond", "triangle", "hexagon"];
const flowShapes = ["terminal", "data", "process", "database", "document", "delay", "manual", "note", "junction"];
Object.assign(toolLabels, {
    terminal: "开始 / 结束", data: "输入 / 输出", document: "文档",
    delay: "延迟", manual: "手动输入", junction: "连接点"
});
const arrowEnds=["start","end"];
const arrowStyles={
    triangle:{label:"▶ 实心三角", path:"M .5 1 L 9.5 5 L .5 9 Z"},
    open:{label:"› 开口箭头", path:"M 1 1 L 9 5 L 1 9", outline:true},
    hollow:{label:"▷ 空心三角", path:"M 1 1 L 9 5 L 1 9 Z", outline:true},
    stealth:{label:"➤ 凹尾箭头", path:"M .5 1 L 9.5 5 L .5 9 L 3 5 Z"},
    diamond:{label:"◆ 菱形", path:"M .5 5 L 5 .5 L 9.5 5 L 5 9.5 Z"},
    circle:{label:"● 圆点", path:"M 9.5 5 A 4.5 4.5 0 1 1 .5 5 A 4.5 4.5 0 1 1 9.5 5 Z"},
    bar:{label:"⊣ 横杠", path:"M 5 1 V 9", outline:true, tip:5}
};
const lineCandidates='line,polyline,path[data-desk-connector],path[marker-start],path[marker-end],path[fill="none"],path[style]';
function isLine(n) {
    if(n.matches("line,polyline,path[data-desk-connector]"))return true;
    if(!n.matches("path"))return false;
    if(n.hasAttribute("marker-start") || n.hasAttribute("marker-end") || n.style.markerStart || n.style.markerEnd)return true;
    const data=n.getAttribute("d") || "";
    return (n.style.fill || n.getAttribute("fill"))==="none" && /^\s*m[^mz]*$/i.test(data);
}
function uid(){return "desk-"+Array.from(crypto.getRandomValues(new Uint32Array(4)),n=>n.toString(16)).join("-");}
function ensureID(n){if(!n.id)n.id=uid();return n.id;}
function markerDefinitions() {
    const root=model.documentElement;
    let defs=root.querySelector(":scope > defs");
    if(!defs){defs=shape("defs");root.prepend(defs);}
    return defs;
}
function marker(color, kind="triangle", size=6) {
    const design=arrowStyles[kind];
    let entry=[...model.querySelectorAll("marker[data-desk-arrow]")].find(n=>
        n.getAttribute("markerUnits")==="userSpaceOnUse" && n.dataset.deskArrow===kind && n.dataset.deskColor===color && parseFloat(n.getAttribute("markerWidth"))===size);
    if(!entry){
        entry=shape("marker",{id:uid(),"data-desk-color":color,"data-desk-arrow":kind,viewBox:"0 0 10 10",
            markerUnits:"userSpaceOnUse",refX:design.tip ?? 9.5,refY:5,markerWidth:size,markerHeight:size,orient:"auto-start-reverse"});
        entry.append(shape("path",design.outline?
            {d:design.path,fill:"none",stroke:color,"stroke-width":1,"stroke-linecap":"round","stroke-linejoin":"round"}:
            {d:design.path,fill:color}));
        markerDefinitions().append(entry);
    }
    return "url(#"+entry.id+")";
}
function arrowAt(n,side) {
    const attr="marker-"+side,view=preview.get(n);
    const written=n.style.getPropertyValue(attr) || n.getAttribute(attr);
    const css=view && frame.contentWindow.getComputedStyle(view);
    const stroke=parseFloat(css?.strokeWidth) || 1;
    const computed=css?.getPropertyValue(attr);
    const reference=(computed || written || "none").match(/#([^'"\s)]+)/)?.[1];
    const definition=reference && model.getElementById(reference);
    if(!definition)return {kind:reference?"custom":"none",size:round(6*stroke),computed:!!computed && !written};
    const saved=definition.getAttribute("data-desk-arrow");
    const kind=Object.hasOwn(arrowStyles,saved)?saved:definition.hasAttribute("data-desk-color")?"triangle":"custom";
    const width=parseFloat(definition.getAttribute("markerWidth")) || (kind==="custom"?3:6);
    const scale=definition.getAttribute("markerUnits")==="userSpaceOnUse"?1:stroke;
    return {kind,size:round(width*scale),width,definition,computed:!written};
}
function writeArrow(n,side,previous,kind,size,color) {
    let value="none";
    if(kind==="custom"){
        if(!previous.definition)return;
        const copy=previous.definition.cloneNode(true);
        duplicateIDs([copy]);
        const height=parseFloat(copy.getAttribute("markerHeight")) || 3;
        if(!copy.hasAttribute("viewBox"))copy.setAttribute("viewBox","0 0 "+previous.width+" "+height);
        setAttrs(copy,{markerUnits:"userSpaceOnUse",markerWidth:size,markerHeight:round(height*size/previous.width)});
        markerDefinitions().append(copy);
        value="url(#"+copy.id+")";
    }else if(kind!=="none")value=marker(color,kind,size);
    const attr="marker-"+side;
    n.setAttribute(attr,value);
    if(previous.computed || n.style.getPropertyValue(attr))n.style.setProperty(attr,value,n.style.getPropertyPriority(attr));
}
function changeArrow(side,{kind,size,scale}) {
    let changed=false;
    for(const n of selected.filter(isLine)){
        const previous=arrowAt(n,side),nextKind=kind ?? previous.kind,nextSize=size ?? (scale?Math.max(.01,round(previous.size*scale)):previous.size);
        if(kind==null && (previous.kind==="none" || previous.kind==="custom" && !previous.definition))continue;
        if(nextKind===previous.kind && nextSize===previous.size)continue;
        const color=frame.contentWindow.getComputedStyle(preview.get(n)).stroke;
        writeArrow(n,side,previous,nextKind,nextSize,color);
        changed=true;
    }
    if(changed)editDone();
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
    case "terminal":
        n = shape("rect", {x, y, width:w, height:h, rx:Math.min(w,h)/2});
        break;
    case "data":
        n = polygon([[x+w*.18,y],[x+w,y],[x+w*.82,y+h],[x,y+h]]);
        break;
    case "document":
        n = shape("path", {d:`M ${x} ${y} h ${w} v ${h*.86} c ${-w*.4} ${-h*.42} ${-w*.6} ${h*.42} ${-w} 0 Z`});
        break;
    case "delay":
        n = shape("path", {d:`M ${x} ${y} h ${w*.55} a ${w*.45} ${h*.5} 0 0 1 0 ${h} H ${x} Z`});
        break;
    case "manual":
        n = polygon([[x,y+h*.25],[x+w,y],[x+w,y+h],[x,y+h]]);
        break;
    case "junction":
        n = shape("circle", {cx, cy, r:Math.min(w,h)/2});
        break;
    case "line":case "arrow":case "elbow":case "curve":
        n=shape(kind==="elbow"?"polyline":kind==="curve"?"path":"line");
        n.setAttribute("data-desk-connector",kind==="arrow"?"line":kind);
        writeEnds(n,a,b);
        if(kind!=="line")n.setAttribute("marker-end",marker("#454545","triangle",round(6*unit)));
        break;
    case "text": n=shape("text",{x:a.x,y:a.y,"font-size":Math.max(unit*10,.5),"font-family":"Helvetica, sans-serif",fill:"#242424"});n.textContent="文字";return n;
    }
    return setAttrs(n,{fill:connectorKinds.includes(kind)?"none":"#eeeeee",stroke:"#454545","stroke-width":round(unit),"stroke-linejoin":"round"});
}
function duplicateIDs(nodes) {
    const mapping=new Map(),all=nodes.flatMap(n=>[n,...n.querySelectorAll("*")]);
    const pools=new Map();
    for(const n of all){
        const pool=n.getAttribute("data-desk-pool");
        if(!pool)continue;
        if(!pools.has(pool))pools.set(pool,uid());
        n.setAttribute("data-desk-pool",pools.get(pool));
    }
    for(const n of all)if(n.hasAttribute(wireMaskKey))clearWireLabelMask(n);
    for(const n of all) if(n.id){const id=uid();mapping.set(n.id,id);n.id=id;}
    for(const n of all) for(const a of [...n.attributes]){
        if(a.localName==="id")continue;
        let v=a.value.replace(/url\((['"]?)#([^)'"]+)\1\)/g,(whole,q,id)=>mapping.has(id)?"url(#"+mapping.get(id)+")":whole);
        if(a.localName==="href" && v[0]==="#" && mapping.has(v.slice(1)))v="#"+mapping.get(v.slice(1));
        if(["data-desk-start","data-desk-end","data-desk-label-for"].includes(a.name)){
            if(!mapping.has(v)){
                n.removeAttribute(a.name);
                n.removeAttribute(a.name+"-port");n.removeAttribute(a.name+"-offset");
                continue;
            }
            v=mapping.get(v);
        }
        if(v!==a.value)n.setAttributeNS(a.namespaceURI,a.name,v);
    }
}
function duplicate(offset=true) {
    const originals=copySelection();
    const clones=originals.map(n=>n.cloneNode(true));duplicateIDs(clones);
    clones.forEach((clone,i)=>originals[i].after(clone));
    selected=clones;paint(false);
    if(offset) for(const n of selected){const s=transformState(n);if(s)transform(s,translate(12,12),true);}
}
function copySelection() {
    return selected.some(n=>n.matches(containerSelector)) ? diagramSelection() : selected;
}
function sharedDefinitions(){
    return [...model.documentElement.querySelectorAll("defs")]
        .filter(d=>!d.parentElement.closest("defs")).flatMap(d=>[...d.children]);
}
function clipboardSVG(nodes=selected) {
    if(!nodes.length)return "";
    const fragment=shape("svg",{"data-desk-fragment":"1"});
    const defs=shape("defs");
    for(const child of sharedDefinitions())defs.append(child.cloneNode(true));
    if(defs.children.length)fragment.append(defs);
    const order=[...nodes].sort((a,b)=>a.compareDocumentPosition(b)&Node.DOCUMENT_POSITION_FOLLOWING?-1:1);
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
    if(selected.length){
        paint(false);
        const offset=translate(12,12);
        for(const state of selected.map(transformState).filter(Boolean))transform(state,offset,true);
        updateConnections(true);commit();
    }
}
function sameParent(){return selected.length && selected.every(n=>n.parentNode===selected[0].parentNode);}
function selectionWithConnectorLabels(){
    const members=new Set(selected);
    const {labels}=connectionIndex ??= indexConnections();
    for(const n of selected)for(const label of labels.get(n) || []){
        const item=label.closest(textBoxSelector) || label;
        if(item.parentNode===n.parentNode && !locked(label))members.add(item);
    }
    return members;
}
function groupSelection(){
    const parent=selected[0].parentNode,members=selectionWithConnectorLabels();
    const order=[...parent.children].filter(n=>members.has(n));
    const group=shape("g",{"data-desk-group":"1"});
    if(order[0].matches(frameShapes) && order.slice(1).some(n=>n.matches("text") || n.querySelector("text")) &&
        enclosedObjects(order[0],new Set(order.slice(1))).length===order.length-1)group.setAttribute("data-desk-resize","frame");
    order.at(-1).after(group);group.append(...order);selected=[group];
}
function canUngroup(g){return g.localName==="g" && !g.matches(textBoxSelector) && !g.matches(containerSelector) && !g.hasAttribute("data-desk-ungrouped");}
function ungroup(g){
    const parent=g.parentNode,children=[...g.children].filter(n=>n.matches(tags));
    // Keep a wrapper if the imported group carries styles, clipping, or a referenced identity.
    // Editable children retain their appearance and definitions inside that wrapper.
    const carriesContext=[...g.attributes].some(a=>!["data-desk-group","data-desk-name","data-desk-resize","transform"].includes(a.name));
    if(carriesContext){g.removeAttribute("data-desk-group");g.setAttribute("data-desk-ungrouped","1");}
    else {
        const t=g.getAttribute("transform");
        if(t)for(const child of children)child.setAttribute("transform",t+" "+(child.getAttribute("transform") || ""));
        for(const n of [...g.childNodes])parent.insertBefore(n,g);g.remove();
    }
    return children;
}
function reorder(kind) {
    const moving=selectionWithConnectorLabels();
    let changed=false;
    for(const p of new Set(selected.map(n=>n.parentElement))){
        const display=new Map();
        const layers=[...p.children].filter(n=>n.namespaceURI===ns && n.matches(tags+",a,svg") &&
            (moving.has(n) || visibleOnCanvas(n,display)));
        let order;
        if(kind==="front" || kind==="back"){
            const kept=layers.filter(n=>!moving.has(n)),moved=layers.filter(n=>moving.has(n));
            order=kind==="front"?[...kept,...moved]:[...moved,...kept];
        }else{
            order=[...layers];
            const step=kind==="forward"?1:-1;
            for(let i=step===1?order.length-2:1;i>=0 && i<order.length;i-=step){
                if(moving.has(order[i]) && !moving.has(order[i+step])){
                    [order[i],order[i+step]]=[order[i+step],order[i]];
                }
            }
        }
        // Reserve each changed slot before moving nodes so that resources stay in place.
        const slots=[];
        for(const [i,n] of layers.entries())if(order[i]!==n){
            const slot=model.createComment("");
            n.before(slot);slots.push([slot,order[i]]);
        }
        for(const [slot,n] of slots)slot.replaceWith(n);
        changed ||= slots.length>0;
    }
    return changed;
}
const alignmentReferences={auto:"自动（单选按画布，多选按选区）",canvas:"画布",last:"最后选中的对象"};
let alignmentReference="auto";
function arrangementObjects(){
    const {attached}=connectionIndex ??= indexConnections();
    // Anchored arrows and their captions follow the arranged geometry.
    return selected.filter(n=>!attached.get(n)?.some(site=>site.target) &&
        (!n.hasAttribute("data-desk-label-for") || !model.getElementById(n.getAttribute("data-desk-label-for"))));
}
function align(key) {
    const entries=arrangementObjects().map(n=>({n,r:bounds(n),delta:0}));
    const axis=["left","center","right","spaceX"].includes(key)?"x":"y",size=axis==="x"?"width":"height";
    if(key.startsWith("space")){
        entries.sort((a,b)=>(a.r[axis]+a.r[size]/2)-(b.r[axis]+b.r[size]/2));
        let pos=entries[0].r[axis];
        const last=entries.at(-1).r,span=last[axis]+last[size]-pos;
        const gap=Math.max(0,(span-entries.reduce((sum,{r})=>sum+r[size],0))/(entries.length-1));
        for(const item of entries){
            item.delta=pos-item.r[axis];pos+=item.r[size]+gap;
        }
    }else{
        const target=alignmentReference==="last"?entries.at(-1).r:
            alignmentReference==="canvas" || entries.length===1?paperBounds():union(entries.map(o=>o.r));
        const factor=["center","middle"].includes(key)?.5:["bottom","right"].includes(key)?1:0;
        for(const item of entries)item.delta=target[axis]+target[size]*factor-(item.r[axis]+item.r[size]*factor);
    }
    const changes=entries.filter(o=>Math.abs(o.delta)>.01)
        .map(({n,delta})=>({state:transformState(n),matrix:axis==="x"?translate(delta,0):translate(0,delta)}));
    applyArrangement(changes);
}
function applyArrangement(changes){
    const valid=changes.filter(o=>o.state);
    if(!valid.length)return;
    const moving = new Set(valid.map(change=>change.state.n));
    for (const {state,matrix} of changes) {
        if (!state?.n.matches(containerSelector) || matrix.a!==1 || matrix.d!==1 || matrix.b || matrix.c) continue;
        for (const child of enclosedObjects(state.n)) {
            if (moving.has(child)) continue;
            const childState=transformState(child);
            if (childState) valid.push({state:childState,matrix});
            moving.add(child);
        }
    }
    const affected=affectedConnections(valid.map(o=>o.state.n));
    for(const {state,matrix} of valid)transform(state,matrix,true);
    updateConnections(true,affected);commit();
}
function paperBounds(){
    const m=art.getScreenCTM(),a=point(baseBox.x,baseBox.y).matrixTransform(m),b=point(baseBox.right,baseBox.bottom).matrixTransform(m);
    return rectBetween(a,b);
}
function around(c,action){return translate(c.x,c.y).multiply(action).translate(-c.x,-c.y);}
function styleTargets(n,key) {
    if(n.matches(textBoxSelector)){
        const text=n.querySelector(":scope > text");
        return text?[text]:[n];
    }
    if(["font-size","font-weight","font-style","font-family"].includes(key)){
        return n.matches("text,tspan")?[n]:[...n.querySelectorAll("text")];
    }
    if(n.localName!=="g")return [n];
    const shapes=[...n.querySelectorAll("rect,circle,ellipse,line,path,polyline,polygon,use")]
        .filter(el=>!el.hasAttribute("data-desk-text-background") && !el.closest(resources) && !locked(el));
    return shapes.length?shapes:[n];
}
function setStyle(n,key,value) {
    for(const item of styleTargets(n,key)){
        if(key==="stroke-dasharray")restoreShaft(item);
        item.style.setProperty(key,value);
        if((key==="stroke" || key==="stroke-width") && isLine(item))for(const side of arrowEnds){
            const previous=arrowAt(item,side);
            if(!Object.hasOwn(arrowStyles,previous.kind))continue;
            if(key==="stroke-width" && previous.definition.getAttribute("markerUnits")==="userSpaceOnUse")continue;
            const color=key==="stroke"?value:previous.definition.dataset.deskColor;
            writeArrow(item,side,previous,previous.kind,previous.size,color);
        }
    }
}
function styleSelected(key,value) {
    for(const n of selected)setStyle(n,key,value);
    if(selected.length)editDone();
}
const alignKeys=["left","center","right","top","middle","bottom","spaceX","spaceY"];
const layerKeys=["front","forward","backward","back"];
const arrangeNames={group:"组合",ungroup:"取消组合",front:"置于顶层",forward:"上移一层",backward:"下移一层",back:"置于底层",left:"左对齐",center:"水平居中",right:"右对齐",top:"顶端对齐",middle:"垂直居中",bottom:"底端对齐",spaceX:"横向等距",spaceY:"纵向等距",flipX:"水平翻转",flipY:"垂直翻转",rotate:"旋转 90°"};
const editNames={duplicate:"制作副本",copy:"复制",cut:"剪切",paste:"粘贴",remove:"删除",lock:"锁定"};
function cloneConnected(side) {
    if(selected.length!==1 || !linkable(selected[0]) || selected[0].matches(containerSelector))return;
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
    const [anchor,...peers]=arrangementObjects();
    if(!peers.length)return;
    const first=bounds(anchor),changes=[];
    for(const n of peers){
        const r=bounds(n);
        const scale=new DOMMatrix().scale(
            key!=="height" && r.width>.01 && first.width>.01?first.width/r.width:1,
            key!=="width" && r.height>.01 && first.height>.01?first.height/r.height:1);
        if(scale.a===1 && scale.d===1)continue;
        const matrix=around(boxCenter(r),scale);
        for(const state of resizeStates([n]))changes.push({state,matrix});
    }
    applyArrangement(changes);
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
    if(action==="ungroup")return selected.some(canUngroup);
    if(alignKeys.includes(action))return arrangementObjects().length>=(action.startsWith("space")?3:1);
    return selected.length>0;
}
function runAction(action){
    if(!enabled(action))return;
    if(action==="paste"){post({kind:"pasteArtwork"});return;}
    if(action==="copy" || action==="cut"){
        const nodes=copySelection();
        post({kind:"copyArtwork",source:clipboardSVG(nodes)}); if(action==="copy")return;
        selected=nodes;
    }
    if(action==="cut" || action==="remove"){selected.forEach(n=>n.remove());selected=[];}
    else if(action==="duplicate"){duplicate();updateConnections(true);commit();return;}
    else if(action==="group")groupSelection();
    else if(action==="ungroup")selected=selected.flatMap(n=>canUngroup(n)?ungroup(n):[n]);
    else if(layerKeys.includes(action)){if(!reorder(action))return;}
    else if(alignKeys.includes(action)){align(action);return;}
    else if(action==="lock"){selected.forEach(n=>n.setAttribute("data-desk-locked","1"));selected=[];}
    else if(["rotate","flipX","flipY"].includes(action)){
        const center=boxCenter(union(selected.map(bounds)));
        const local=action==="rotate"?new DOMMatrix().rotate(90):new DOMMatrix().scale(action==="flipX"?-1:1,action==="flipY"?-1:1);
        for(const n of selected){const state=transformState(n);if(state)transform(state,around(center,local),true);}
    }
    editDone();
}
