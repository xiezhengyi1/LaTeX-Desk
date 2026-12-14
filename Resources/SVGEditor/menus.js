let insertionPoint=null,imagePoint=null,fragmentTarget=null;
const symbols={
    "服务器":"M3 4H21V10H3Z M3 14H21V20H3Z M6 7H7 M6 17H7 M16 7H18 M16 17H18",
    "数据库":"M4 6C4 1 20 1 20 6S4 11 4 6ZM4 6V18C4 23 20 23 20 18V6 M4 12C4 17 20 17 20 12",
    "网关":"M3 20V4H21V20 M7 20V8H17V20 M10 12L13 15L10 18 M13 15H21",
    "智能体":"M5 8H19Q21 8 21 10V18Q21 20 19 20H5Q3 20 3 18V10Q3 8 5 8Z M12 8V3 M10 3H14 M7 12H8 M16 12H17 M9 16H15",
    "文档":"M5 2H14L20 8V22H5Z M14 2V8H20 M8 12H17 M8 16H15",
    "用户":"M16 7A4 4 0 1 1 8 7A4 4 0 1 1 16 7Z M3 21Q3 14 12 14Q21 14 21 21",
    "云":"M6 18C0 18 1 9 6 9C8 1 18 2 19 10C25 10 25 18 19 18Z",
    "盾牌":"M12 2L21 6V12Q21 18 12 22Q3 18 3 12V6Z M7 12L11 15L17 8",
    "网络":"M9 2H15V7H9Z M2 17H8V22H2Z M16 17H22V22H16Z M12 7V12 M5 17V12H19V17",
    "视频":"M3 5H15V19H3Z M15 10L21 7V17L15 14"
};
function insertNode(n){model.documentElement.append(n);selected=[n];tool="select";surface.style.cursor="default";editDone();}
function insertShape(kind){
    if(!insertionPoint){setTool(kind);surface.focus();return;}
    const w=camera.width*.14,h=camera.height*.10,c=insertionPoint;
    const n=createShape(kind,point(c.x-w/2,c.y-h/2),point(c.x+w/2,c.y+h/2));
    if(kind==="text")setAttrs(n,{x:c.x,y:c.y});
    insertNode(n);if(kind==="text")editText(n,{selectAll:true});
}
function makeSymbol(name,c,size){
    const s=size/24;
    const g=shape("g",{"data-desk-group":"1","data-desk-name":name,transform:"translate("+(c.x-12*s)+" "+(c.y-12*s)+") scale("+s+")"});
    g.append(shape("path",{d:symbols[name],fill:"none",stroke:"#333333","stroke-width":"1.7","stroke-linecap":"round","stroke-linejoin":"round"}));
    return g;
}
function insertSymbol(name){
    insertNode(makeSymbol(name,insertionPoint || boxCenter(camera),Math.min(camera.width,camera.height)*.085));
}
function insertVector(markup,name,keepPosition,target=null){
    const doc=new DOMParser().parseFromString(markup,"image/svg+xml");
    if(doc.querySelector("parsererror") || doc.documentElement.namespaceURI!==ns)throw Error("请粘贴包含 SVG 命名空间的图形。");
    const root=doc.documentElement;
    if(target){
        if(!target.isConnected || locked(target))throw Error("此对象已无法编辑。");
        if(!root.matches(tags))throw Error("请保留一个 SVG 对象作为根元素。");
        const replacement=model.importNode(root,true);
        if(target.id && !replacement.id)replacement.id=target.id;
        if(name)replacement.setAttribute("data-desk-name",name);else replacement.removeAttribute("data-desk-name");
        target.replaceWith(replacement);selected=[replacement];editDone();return;
    }
    const wrapper=shape("g",{"data-desk-group":"1"});
    if(name)wrapper.setAttribute("data-desk-name",name);
    if(root.localName==="svg"){
        for(const attr of root.attributes)if(["fill","stroke","stroke-width","color","font-family","font-size","style","transform"].includes(attr.name))wrapper.setAttribute(attr.name,attr.value);
    }
    const shapes=root.localName==="svg"?[...root.children]:[root];
    for(const el of shapes)wrapper.append(model.importNode(el,true));
    for(const el of [wrapper,...wrapper.querySelectorAll("*")]){
        if(!wrapper.contains(el))continue;
        if(el.namespaceURI!==ns || !el.matches("g,path,rect,line,circle,ellipse,polyline,polygon,text,tspan,title,desc,defs,linearGradient,radialGradient,stop,clipPath,mask,use,marker,symbol")){
            el.remove();continue;
        }
        for(const a of [...el.attributes]){
            if(a.localName.startsWith("on") || a.localName==="href" && !a.value.startsWith("#"))el.removeAttributeNode(a);
        }
    }
    if(!wrapper.querySelector("path,rect,line,circle,ellipse,polyline,polygon,text,use"))throw Error("没有可编辑的矢量对象。");
    duplicateIDs([wrapper]);
    const single=wrapper.childElementCount===1 && wrapper.attributes.length===(name?2:1) ? wrapper.firstElementChild : null;
    const n=single || wrapper;
    if(n.localName==="g")n.setAttribute("data-desk-group","1");
    if(name)n.setAttribute("data-desk-name",name);
    model.documentElement.append(n);
    selected=[n];paint(false);
    if(!keepPosition){
        const r=bounds(n),st=transformState(n),at=(insertionPoint || boxCenter(camera)).matrixTransform(art.getScreenCTM());
        if(st){const c=boxCenter(r);transform(st,translate(at.x-c.x,at.y-c.y),true);}
    }
    updateConnections(true);commit();
}
function vectorDialog(target=null){
    $("vectorForm").reset();$("vectorError").textContent="";$("vectorDialog").showModal();
    fragmentTarget=target;
    $("positionChoice").hidden=!!target;
    $("vectorTitle").textContent=target?"编辑对象 SVG":"插入矢量图形";
    $("commitVector").textContent=target?"应用":"插入";
    if(target){
        $("vectorName").value=target.getAttribute("data-desk-name") || "";
        $("vectorFragment").value=new XMLSerializer().serializeToString(target);
    }
    $("vectorFragment").focus();
}
$("objectXML").onclick=()=>{if(selected.length===1)vectorDialog(selected[0]);};
$("vectorForm").onsubmit=e=>{e.preventDefault();try{
    insertVector($("vectorFragment").value,$("vectorName").value.trim(),!!fragmentTarget || $("originalPosition").checked,fragmentTarget);$("vectorDialog").close();fragmentTarget=null;
}catch(error){$("vectorError").textContent=error.message;}};
$("cancelVector").onclick=()=>$("vectorDialog").close();
globalThis.svgDesk.vector=(markup,name)=>{try{insertVector(markup,name,false);}catch(error){vectorDialog();$("vectorError").textContent=error.message;}};

const entry=(title,act,trail="",disabled=false)=>({title,act,trail,disabled});
const branch=(title,children)=>({title,children});
const editShortcuts={group:"⌘G",ungroup:"⇧⌘G",duplicate:"⌘D",copy:"⌘C",cut:"⌘X",paste:"⌘V",remove:"⌫",
    forward:"⌘]",backward:"⌘[",front:"⇧⌘]",back:"⇧⌘["};
const commands=keys=>keys.map(key=>entry(arrangeNames[key] || editNames[key],()=>runAction(key),editShortcuts[key],!enabled(key)));
function shapeChoices(keys, action=insertShape) {
    return keys.map(kind=>({...entry(toolLabels[kind],()=>action(kind)), outline:kind}));
}
function outlineIcon(kind) {
    const icon=document.createElementNS(ns,"svg");
    setAttrs(icon,{viewBox:"0 0 26 22",class:"menu-glyph","aria-hidden":"true",focusable:"false"});
    const outline=createShape(kind,point(2,3),point(24,19));
    icon.append(setAttrs(outline,{fill:"none",stroke:"currentColor","stroke-width":1.6}));
    return icon;
}
function insertEntries(){
    return [
        branch("形状",shapeChoices([...basicShapes,...flowShapes])),
        branch("容器与泳道", [
            entry("智能容器",()=>insertContainers("box")),
            entry("横向泳道",()=>insertContainers("row")),
            entry("纵向泳道",()=>insertContainers("column"))
        ]),
        branch("图标",[...Object.keys(symbols).map(name=>entry(name,()=>insertSymbol(name))),null,
            entry("从 SVG 文件…",()=>post({kind:"importVector"})),entry("从 SVG 片段…",()=>vectorDialog())]),
        entry("文本框",()=>insertShape("text"),"T"),
        branch("线条与连接符",connectorKinds.map(k=>entry(toolLabels[k],()=>insertShape(k)))),
        entry("图片…",()=>{imagePoint=insertionPoint;post({kind:"importImage"});}),
        branch("模板",[entry("判断流程",()=>template("flow")),entry("三层架构",()=>template("arch"))])
    ];
}
function arrangeEntries(){
    return [branch("自动布局",layoutEntries), ...commands(["group","ungroup"]),null,
        branch("对齐与分布",[
            ...commands(alignKeys),null,branch("对齐基准",Object.entries(alignmentReferences)
                .map(([key,title])=>entry(title,()=>{alignmentReference=key;},key===alignmentReference?"✓":"")))
        ]),branch("图层顺序",commands(layerKeys)),
        branch("旋转与翻转",commands(["flipX","flipY","rotate"])),
        branch("统一尺寸",[["width","等宽"],["height","等高"],["both","同尺寸"]].map(([k,t])=>entry(t,()=>matchSize(k),"",arrangementObjects().length<2))),
        branch("复制并连线",[["e","向右"],["w","向左"],["n","向上"],["s","向下"]].map(([k,t])=>entry(t,()=>cloneConnected(k),"",selected.length!==1)))];
}
function canvasEntries(){
    return [entry("对象列表",()=>showPanel("layers")),entry("画布范围（viewBox）…",openViewBox),
        entry("适应选区",()=>canvasCommand("fitSelected"),"",!selected.length),entry("裁到图形边界",()=>canvasCommand("crop")),
        entry("查找与替换文字…",()=>canvasCommand("find"),"⌘F"),null,
        branch("论文插图",[
            ...(linkedFigurePath?[entry(linkedFigurePath,null,"",true)]:[]),
            entry(linkedFigurePath?"更改关联的 PDF…":"关联 PDF 并编译…",()=>post({kind:"linkFigure"})),
            ...(linkedFigurePath?[entry("复制 LaTeX 引用",()=>post({kind:"copyFigureReference"})),
                entry("取消关联",()=>post({kind:"unlinkFigure"}))]:[])
        ]),
        branch("导出",["svg","pdf","png"].map(k=>entry(k.toUpperCase()+"…",()=>exportArt(k))))];
}
// Work in the frame's own axes, so a rotated module keeps its original box.
function enclosedObjects(n,candidates){
    if(!n?.matches("g,rect,path,polygon,circle,ellipse"))return [];
    const v=preview.get(n),frameBox=v.getBBox(),matrix=v.getScreenCTM();
    if(!frameBox.width || !frameBox.height || !matrix || !Number.isFinite(matrix.inverse().a))return [];
    const inv=matrix.inverse(),inside=[];
    for(let other=n.nextElementSibling;other;other=other.nextElementSibling){
        if(candidates && !candidates.has(other))continue;
        if(!other.matches(tags) || locked(other) || other.querySelector('[data-desk-locked="1"]'))continue;
        const view=preview.get(other);
        if(!view?.getClientRects().length || frame.contentWindow.getComputedStyle(view).visibility!=="visible")continue;
        const box=view.getBBox(),m=view.getScreenCTM();
        if(!m || (!box.width && !box.height))continue;
        const from=inv.multiply(m);
        const within=[[0,0],[1,0],[1,1],[0,1]].every(([x,y])=>{
            const p=point(box.x+x*box.width,box.y+y*box.height).matrixTransform(from);
            return p.x>=frameBox.x-.001 && p.x<=frameBox.x+frameBox.width+.001 &&
                p.y>=frameBox.y-.001 && p.y<=frameBox.y+frameBox.height+.001;
        });
        if(within)inside.push(other);
    }
    return inside;
}
function objectEntries(stack,members=[]){
    const frameNode=selected.length===1?selected[0]:null;
    const contents=enclosedObjects(frameNode);
    const selection=[];
    if(stack.length>1)selection.push(branch("选取重叠对象",stack.map(n=>entry(caption(n),()=>{choose([n]);surface.focus();},selected.includes(n)?"✓":""))));
    if(members.length)selection.push(branch("选取组内对象",members.map(n=>entry(caption(n),()=>pick(n)))));
    if(contents.length)selection.push(entry("连同框内对象选择",()=>{choose([frameNode,...contents]);surface.focus();}));

    const line=selected.some(isLine);
    const reversible=selected.some(n=>ends(preview.get(n)));
    const bend=selected.some(n=>n.hasAttribute("data-desk-bend") ||
        n.localName==="polyline" && (isElbow(n) || preview.get(n).points.numberOfItems>2));
    return [entry("属性…",()=>showPanel("properties")),entry("编辑文字",()=>beginLabel(selected[0]),"↵",selected.length!==1),
        ...selection,branch("容器与泳道",containerEntries(frameNode)),entry("保存到我的图形…",()=>stencilDialog()),
        null,...commands(["copy","cut","duplicate"]),branch("排列",arrangeEntries()),entry("格式刷",startBrush),
        branch("替换外形",shapeChoices(["rect","roundrect","ellipse","diamond","hexagon"],replaceOutline)),
        ...(line?[branch("线条",[entry("端点样式与大小…",()=>showPanel("properties")),entry("反转方向",reverseConnector,"",!reversible),entry("重置折点",resetBend,"",!bend),
            ...[["end","末端箭头"],["start","起点箭头"],["both","双向箭头"],["none","无箭头"]].map(([v,t])=>entry(t,()=>setArrowHeads(v)))])]:[]),
        entry("编辑对象 SVG…",()=>vectorDialog(selected[0]),"",selected.length!==1),null,...commands(["lock","remove"])];
}
const menuRoot=$("context");
let menuOwner, hoverTimer, hoverRow;
function cancelMenuHover() {
    clearTimeout(hoverTimer);
    hoverRow=null;
}
function dismissMenu(restore=false) {
    cancelMenuHover();
    menuRoot.hidden=true;
    menuRoot.replaceChildren();
    if(restore)menuOwner?.focus({preventScroll:true});
}
function closeChildren(panel) {
    while(panel.nextElementSibling)panel.nextElementSibling.remove();
    panel.classList.remove("covered");
    const opener=panel.querySelector('[aria-expanded="true"]');
    if(opener){
        opener.setAttribute("aria-expanded","false");
        opener.removeAttribute("aria-controls");
    }
}
function returnToParent(panel) {
    const parent=panel.previousElementSibling;
    if(!parent)return;
    cancelMenuHover();
    const opener=parent.querySelector('[aria-expanded="true"]');
    closeChildren(parent);
    opener?.focus({preventScroll:true});
}
function positionMenu(panel,x,y) {
    const inset=3;
    panel.style.left=Math.max(inset,Math.min(x,innerWidth-panel.offsetWidth-inset))+"px";
    panel.style.top=Math.max(inset,Math.min(y,innerHeight-panel.offsetHeight-inset))+"px";
}
function openChild(parent,opener,items,focus=false) {
    if(opener.getAttribute("aria-expanded")!=="true"){
        closeChildren(parent);
        const panel=makeMenu(typeof items==="function"?items():items,opener.title);
        opener.setAttribute("aria-expanded","true");
        opener.setAttribute("aria-controls",panel.id);
        const row=opener.getBoundingClientRect(), box=parent.getBoundingClientRect();
        const fitsRight=innerWidth-box.right>=panel.offsetWidth+3, fitsLeft=box.left>=panel.offsetWidth+3;
        const left=fitsLeft && (!fitsRight || parent.dataset.side==="left");
        panel.dataset.side=left?"left":"right";
        if(fitsLeft || fitsRight) {
            positionMenu(panel,left?box.left-panel.offsetWidth+1:box.right-1,row.top-4);
        } else {
            const back=button("‹ 返回",()=>returnToParent(panel));
            back.setAttribute("role","menuitem");
            panel.prepend(back,document.createElement("hr"));
            parent.classList.add("covered");
            positionMenu(panel,box.left,box.top);
        }
    }
    if(focus || parent.classList.contains("covered"))parent.nextElementSibling.querySelector("button:enabled")?.focus();
}
function makeMenu(items,label) {
    const panel=document.createElement("div");
    panel.className="menu-panel";
    panel.id="desk-menu-"+menuRoot.childElementCount;
    panel.setAttribute("role","menu");
    panel.setAttribute("aria-label",label);
    for(const item of items){
        if(!item){panel.append(document.createElement("hr"));continue;}
        const row=button(item.title,()=>{
            cancelMenuHover();
            if(item.children){openChild(panel,row,item.children,true);return;}
            dismissMenu(true);
            item.act();
        });
        row.setAttribute("role","menuitem");
        row.disabled=!!item.disabled;
        if(item.outline)row.append(outlineIcon(item.outline));
        if(item.children){
            row.setAttribute("aria-haspopup","menu");
            row.setAttribute("aria-expanded","false");
        }
        if(item.children || item.trail){
            const hint=document.createElement("span");
            hint.className="trail";hint.setAttribute("aria-hidden","true");
            hint.textContent=item.children?"›":item.trail;
            row.append(hint);
        }
        // A stationary pointer can acquire a new row when a narrow submenu covers
        // its parent. Only actual mouse movement should open the next level.
        row.onpointermove=e=>{
            if(e.pointerType==="touch" || hoverRow===row)return;
            cancelMenuHover();
            hoverRow=row;
            row.focus({preventScroll:true});
            // Give the pointer time to cross a neighboring row diagonally into an open menu.
            hoverTimer=setTimeout(()=>{
                if(item.children)openChild(panel,row,item.children);
                else closeChildren(panel);
            },panel.nextElementSibling?240:110);
        };
        row.onpointerleave=cancelMenuHover;
        panel.append(row);
    }
    panel.onscroll=()=>{cancelMenuHover();closeChildren(panel);};
    menuRoot.append(panel);
    return panel;
}
function openMenu(items,x,y,owner) {
    dismissMenu();
    menuOwner=owner;
    menuRoot.hidden=false;
    const panel=makeMenu(items,owner.getAttribute("aria-label") || owner.title || "画布菜单");
    positionMenu(panel,x,y);
    panel.querySelector("button:enabled")?.focus({preventScroll:true});
}
for(const [id,items] of [["insertMenu",insertEntries],["arrangeMenu",arrangeEntries],["canvasMenu",canvasEntries]]){
    const b=$(id);b.setAttribute("aria-haspopup","menu");b.onclick=()=>{
        if(!art)return;insertionPoint=null;
        const r=b.getBoundingClientRect();
        openMenu(id==="insertMenu"?[...items(),null,entry("选择工具",()=>setTool("select"),"V"),
            entry("连续绘制",()=>{repeatTool=!repeatTool;},repeatTool?"✓":"")]:items(),r.left,r.bottom+2,b);
    };
}
surface.oncontextmenu=e=>{
    if(!art || e.target===$("inline"))return;
    e.preventDefault();const p=screenPoint(e),drill=e.metaKey,target=drill?hitAt(p,true):guardedHit(p,e);
    insertionPoint=inRoot(p);
    if(!target)choose([]);else if(!selected.includes(target))choose([target]);
    const members=target?.getAttribute("data-desk-group")==="1"?hitStack(p,true).filter(n=>n!==target && target.contains(n)):[];
    openMenu(target?objectEntries(hitStack(p,drill),members):[...insertEntries(),null,...commands(["paste"]),entry("画布范围（viewBox）…",openViewBox)],e.clientX,e.clientY,surface);
};
document.addEventListener("pointerdown",e=>{if(!e.target.closest("#context"))dismissMenu();},true);
menuRoot.onkeydown=e=>{
    const panel=e.target.closest(".menu-panel");
    if(!panel)return;
    cancelMenuHover();
    const rows=[...panel.querySelectorAll("button:enabled")], i=rows.indexOf(document.activeElement);
    switch(e.key){
    case "Escape": dismissMenu(true);break;
    case "ArrowLeft": returnToParent(panel);break;
    case "ArrowRight": document.activeElement.closest("[aria-haspopup]")?.click();break;
    case "ArrowDown": case "ArrowUp":
        closeChildren(panel);
        rows[(i+(e.key==="ArrowDown"?1:-1)+rows.length)%rows.length]?.focus();break;
    case "Tab": dismissMenu(true);e.stopPropagation();return;
    default:return;
    }
    e.preventDefault();e.stopPropagation();
};
window.addEventListener("resize",()=>{if(!menuRoot.hidden)dismissMenu(true);});
window.addEventListener("blur",()=>dismissMenu());
$("canvasMode").setAttribute("aria-pressed","true");
