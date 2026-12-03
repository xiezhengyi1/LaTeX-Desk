const expandedLayers=new WeakSet();
let layerModel,layerSource,layerQuery;
const layerButtons=new Map();
$("layerSearch").oninput=()=>listLayers();
$("layerSearch").onkeydown=e=>{
    if(e.key==="Escape" && e.target.value){e.preventDefault();e.target.value="";listLayers();}
};
function listLayers(force=false){
    const host=$("layerRows"),query=$("layerSearch").value.trim().toLocaleLowerCase();
    if(!force && model===layerModel && source===layerSource && query===layerQuery){
        for(const [n,b] of layerButtons)b.setAttribute("aria-pressed",selected.includes(n));
        return;
    }
    layerModel=model;layerSource=source;layerQuery=query;layerButtons.clear();host.replaceChildren();
    if(!art)return;
    const children=new Map(),matches=new Set();
    for(const n of objects()){
        const parent=n.parentElement.closest(tags) || model.documentElement;
        if(!children.has(parent))children.set(parent,[]);
        children.get(parent).push(n);
        if(query){
            const value=[caption(n),n.id,shapeNames[n.localName],n.matches("text")?labelValue(n):""].join(" ").toLocaleLowerCase();
            if(value.includes(query)){
                for(let a=n;a && a!==model.documentElement;a=a.parentElement)matches.add(a);
            }
        }
    }
    function appendChildren(parent,depth){
        for(const n of (children.get(parent) || []).slice().reverse()){
            if(query && !matches.has(n))continue;
            const branches=children.get(n);
            const expanded=query?branches?.some(c=>matches.has(c)):expandedLayers.has(n);
            host.append(layerRow(n,depth,branches?.length>0,expanded));
            if(expanded)appendChildren(n,depth+1);
        }
    }
    appendChildren(model.documentElement,0);
    if(!host.childElementCount){
        const msg=document.createElement("div");msg.className="layer-empty";
        msg.textContent=query?"没有匹配的对象":"画布中没有对象";host.append(msg);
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
    const select=button(caption(n),e=>{
        const next=e.shiftKey?(selected.includes(n)?selected.filter(o=>o!==n):[...selected,n]):[n];
        choose(next);
    },"选择对象 · ⇧ 多选 · 双击查看属性");
    select.className="layerName";select.disabled=locked(n) || !!n.closest('[display="none"]');
    select.setAttribute("aria-pressed",selected.includes(n));layerButtons.set(n,select);
    select.ondblclick=()=>{choose([n]);showPanel("properties");};
    const more=button("···",()=>{
        const r=more.getBoundingClientRect();
        const contents=select.disabled?[]:enclosedObjects(n);
        openMenu([
            entry("在画布中定位",()=>{choose([n]);canvasCommand("fitSelected");},"",select.disabled),
            ...(contents.length?[entry("连同框内对象选择",()=>{choose([n,...contents]);surface.focus();})]:[]),
            entry("重命名…",()=>{
                const input=document.createElement("input");input.value=caption(n);select.replaceWith(input);input.focus();input.select();
                input.onkeydown=e=>{
                    if(e.key==="Enter" && input.value.trim()){n.setAttribute("data-desk-name",input.value.trim());editDone();listLayers(true);}
                    if(e.key==="Escape")listLayers(true);
                };
                input.onblur=()=>{if(input.isConnected)listLayers(true);};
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
    row.append(select,more);return row;
}
