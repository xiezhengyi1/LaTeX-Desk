const expandedLayers=new WeakSet();
let layerTree=null,layerQuery;
const layerScroll=$("layerRows"),layerContent=$("layerContent"),mountedLayers=new Map();
$("layerSearch").oninput=()=>listLayers();
$("layerSearch").onkeydown=e=>{
    if(e.key==="Escape" && e.target.value){e.preventDefault();e.target.value="";listLayers();}
};
layerScroll.addEventListener("scroll",renderLayers,{passive:true});
new ResizeObserver(renderLayers).observe(layerScroll);
const layerRowHeight=()=>2*parseFloat(getComputedStyle(document.documentElement).fontSize);
const layerSelectable=n=>!locked(n) && visibleOnCanvas(n);
layerScroll.addEventListener("keydown",e=>{
    if(!layerTree?.length || e.metaKey || e.ctrlKey || e.altKey || e.shiftKey ||
        (e.target!==layerScroll && !e.target.matches(".layerName")))return;
    if(!["ArrowUp","ArrowDown","Home","End"].includes(e.key))return;
    const backwards=e.key==="ArrowUp" || e.key==="End",step=backwards?-1:1;
    const current=Number(e.target.closest(".layer")?.dataset.index ?? (backwards?layerTree.length:-1));
    let i=e.key==="Home"?0:e.key==="End"?layerTree.length-1:current+step;
    e.preventDefault();e.stopPropagation();
    for(;i>=0 && i<layerTree.length;i+=step)if(layerSelectable(layerTree[i].n)){
        const height=layerRowHeight(), top=layerScroll.scrollTop, viewport=layerScroll.clientHeight;
        if(i*height<top)layerScroll.scrollTop=i*height;
        else if((i+1)*height>top+viewport)layerScroll.scrollTop=(i+1)*height-viewport;
        renderLayers();
        mountedLayers.get(i)?.select.focus({preventScroll:true});
        return;
    }
});
function listLayers(force=false){
    const query=$("layerSearch").value.trim().toLocaleLowerCase();
    if(force || !layerTree || query!==layerQuery){
        const newSearch=query!==layerQuery;
        layerQuery=query;
        layerTree=art?collectLayerRows(query):[];
        mountedLayers.clear();layerContent.replaceChildren();
        if(newSearch)layerScroll.scrollTop=0;
        if(!layerTree.length){
            const msg=document.createElement("div");msg.className="layer-empty";
            msg.textContent=query?"没有匹配的对象":"画布中没有对象";layerContent.append(msg);
        }
    }
    renderLayers();
}
function collectLayerRows(query){
    const children=new Map(),matches=new Set();
    for(const n of objects()){
        if(n.parentElement.matches(textBoxSelector))continue;
        const parent=n.parentElement.closest(tags) || model.documentElement;
        if(!children.has(parent))children.set(parent,[]);
        children.get(parent).push(n);
        if(query){
            const text=n.matches("text")?n:n.matches(textBoxSelector)?n.querySelector(":scope > text"):null;
            const value=[caption(n),n.id,shapeNames[n.localName],text?labelValue(text):""].join(" ").toLocaleLowerCase();
            if(value.includes(query)){
                for(let a=n;a && a!==model.documentElement;a=a.parentElement)matches.add(a);
            }
        }
    }
    const rows=[];
    function collectChildren(parent,depth){
        const siblings=children.get(parent) || [];
        for(let i=siblings.length-1;i>=0;i--){
            const n=siblings[i];
            if(query && !matches.has(n))continue;
            const branches=children.get(n);
            const expanded=query?branches?.some(c=>matches.has(c)):expandedLayers.has(n);
            rows.push({n,depth,hasChildren:branches?.length>0,expanded});
            if(expanded)collectChildren(n,depth+1);
        }
    }
    collectChildren(model.documentElement,0);
    return rows;
}
function renderLayers(){
    if(!showLayers || !layerTree)return;
    const height=layerRowHeight();
    layerContent.style.height=layerTree.length?layerTree.length*height+"px":"";
    const overscan=8,top=layerScroll.scrollTop,viewport=layerScroll.clientHeight;
    const first=Math.max(0,Math.floor(top/height)-overscan);
    const last=Math.min(layerTree.length,Math.ceil((top+viewport)/height)+overscan);
    for(const [i,{row}] of mountedLayers){
        if(i<first || i>=last){mountedLayers.delete(i);row.remove();}
    }
    const selection=new Set(selected);
    let next=null;
    for(let i=last-1;i>=first;i--){
        const {n,depth,hasChildren,expanded}=layerTree[i];
        if(!mountedLayers.has(i)){
            const controls=layerRow(n,depth,hasChildren,expanded);
            controls.row.dataset.index=i;
            mountedLayers.set(i,controls);
            layerContent.insertBefore(controls.row,next);
        }
        const {row,select}=mountedLayers.get(i);
        row.style.top=i*height+"px";
        const pressed=String(selection.has(n));
        if(select.getAttribute("aria-pressed")!==pressed)select.setAttribute("aria-pressed",pressed);
        next=row;
    }
}
function layerRow(n,depth,hasChildren,expanded){
    const row=document.createElement("div");row.className="layer";row.style.setProperty("--depth",Math.min(depth,8));
    if(hasChildren && !layerQuery){
        const arrow=button(expanded?"▾":"▸",()=>{
            if(expandedLayers.has(n))expandedLayers.delete(n);else expandedLayers.add(n);
            listLayers(true);
        },expanded?"收起组合":"展开组合");
        arrow.className="disclose";arrow.setAttribute("aria-expanded",!!expanded);arrow.setAttribute("aria-label",arrow.title+" · "+caption(n));row.append(arrow);
    }else{
        const space=document.createElement("span");space.className="indent";row.append(space);
    }
    const select=button(caption(n),e=>pick(n,extendsSelection(e)),"选择对象 · ⌘ 或 ⇧ 点击多选 · 双击查看属性");
    select.className="layerName";select.disabled=!layerSelectable(n);
    select.ondblclick=e=>{if(!e.metaKey && !e.shiftKey){choose([n]);showPanel("properties");}};
    const more=button("···",()=>{
        const r=more.getBoundingClientRect();
        const contents=select.disabled?[]:enclosedObjects(n);
        openMenu([
            entry("在画布中定位",()=>{choose([n]);canvasCommand("fitSelected");},"",select.disabled),
            ...(contents.length?[entry("连同框内对象选择",()=>{choose([n,...contents]);surface.focus();})]:[]),
            branch("图层顺序",layerKeys.map(key=>entry(arrangeNames[key],()=>{
                if(!selected.includes(n))pick(n);
                runAction(key);
            },editShortcuts[key],select.disabled))),
            entry("重命名…",()=>{
                const input=document.createElement("input");input.value=caption(n);select.replaceWith(input);input.focus();input.select();
                input.onkeydown=e=>{
                    if(e.key==="Enter" && input.value.trim()){n.setAttribute("data-desk-name",input.value.trim());editDone();}
                    if(e.key==="Escape") input.replaceWith(select);
                };
                input.onblur=()=>{if(input.isConnected)input.replaceWith(select);};
            }),
            entry(n.getAttribute("display")==="none"?"显示":"隐藏",()=>{
                if(n.getAttribute("display")==="none"){
                    const old=n.getAttribute("data-desk-display");
                    if(old)n.setAttribute("display",old);else n.removeAttribute("display");
                    n.removeAttribute("data-desk-display");
                }else{
                    if(n.hasAttribute("display"))n.setAttribute("data-desk-display",n.getAttribute("display"));
                    n.setAttribute("display","none");selected=selected.filter(s=>!n.contains(s));
                }
                editDone();
            }),
            entry(n.hasAttribute("data-desk-locked")?"解锁":"锁定",()=>{
                if(n.hasAttribute("data-desk-locked"))n.removeAttribute("data-desk-locked");
                else n.setAttribute("data-desk-locked","1");editDone();
            })
        ],r.left,r.bottom,more);
    },"对象操作 · "+caption(n));
    more.setAttribute("aria-label",more.title);more.setAttribute("aria-haspopup","menu");
    row.oncontextmenu=e=>{e.preventDefault();more.click();};
    row.append(select,more);return {row,select};
}
