let linkedFigurePath="";
let repeatTool=false, styleSample=null, painting=false;
function button(text,action,title){
    const b=document.createElement("button");b.type="button";b.textContent=text;b.title=title || text;b.onclick=action;return b;
}
const viewBoxFields=["x","y","width","height"].map(key=>$("dim-"+key));
function openViewBox(){
    if(!art || $("geometry").open)return;
    finishText(true);
    const saved=model.documentElement.getAttribute("viewBox")?.trim().split(/[\s,]+/).map(Number);
    const values=saved?.length===4 && saved.every(Number.isFinite) && saved[2]>0 && saved[3]>0
        ?saved:[baseBox.x,baseBox.y,baseBox.width,baseBox.height];
    viewBoxFields.forEach((input,i)=>{
        input.setCustomValidity("");
        input.value=values[i];
    });
    $("syncOutputSize").checked=false;
    $("geometry").showModal();
    viewBoxFields[0].select();
}
function applyViewBox(values,syncOutputSize){
    const root=model.documentElement,viewBox=values.join(" ");
    const width=String(values[2]),height=String(values[3]);
    if(root.getAttribute("viewBox")===viewBox &&
        (!syncOutputSize || root.getAttribute("width")===width && root.getAttribute("height")===height))return;
    setChangedAttribute(root,"viewBox",viewBox);
    if(syncOutputSize)setAttrs(root,{width,height});
    camera=null;
    editDone();
}
$("editViewBox").onclick=openViewBox;
$("cancelSize").onclick=()=>$("geometry").close();
for(const input of viewBoxFields)input.oninput=()=>input.setCustomValidity("");
$("geometryForm").onsubmit=e=>{
    e.preventDefault();
    const values=viewBoxFields.map(input=>input.valueAsNumber);
    const invalid=viewBoxFields.find((input,i)=>!Number.isFinite(values[i]) || i>=2 && values[i]<=0);
    if(invalid){
        invalid.setCustomValidity(Number.isFinite(invalid.valueAsNumber)?"宽度和高度须大于 0。":"请输入有效数字。");
        invalid.reportValidity();
        return;
    }
    $("geometry").close();
    applyViewBox(values,$("syncOutputSize").checked);
};
function takeStyle(){
    if(!selected.length)return;
    const css=frame.contentWindow.getComputedStyle(preview.get(styleTargets(selected[0],"fill")[0]));
    styleSample=Object.fromEntries(["fill","fill-opacity","stroke","stroke-width","stroke-dasharray","opacity","font-family","font-size","font-weight","font-style"].map(k=>[k,css.getPropertyValue(k)]));
    styleSample["stroke-dasharray"]=originalDash(preview.get(styleTargets(selected[0],"fill")[0]),css);
}
function applyStyle(nodes){
    if(!styleSample)return;for(const n of nodes)for(const [k,v] of Object.entries(styleSample))setStyle(n,k,v);
    editDone();
}
function startBrush(){takeStyle();if(!styleSample)return;painting=true;surface.style.cursor="copy";}
surface.addEventListener("pointerdown",e=>{
    if(!painting || e.button!==0)return;e.stopImmediatePropagation();e.preventDefault();
    const target=hitAt(screenPoint(e));if(target){painting=false;choose([target]);applyStyle([target]);surface.style.cursor="default";}
},true);
for(const k of ["fill","stroke"])$(k).onchange=e=>styleSelected(k,e.target.value);
$("clearFill").onclick=()=>styleSelected("fill","none");
$("pen").onchange=e=>{if(e.target.validity.valid && e.target.value)styleSelected("stroke-width",e.target.value);};
$("clearStroke").onclick=()=>styleSelected("stroke","none");
$("dash").onchange=e=>styleSelected("stroke-dasharray",e.target.value || "none");
function setArrowHeads(kind){
    for(const n of selected.filter(isLine)){
        const color=frame.contentWindow.getComputedStyle(preview.get(n)).stroke;
        for(const side of arrowEnds){
            const previous=arrowAt(n,side);
            const enabled=[side,"both"].includes(kind);
            if(enabled && previous.kind!=="none")continue;
            writeArrow(n,side,previous,enabled?"triangle":"none",previous.size,color);
        }
    }editDone();
}
function template(kind){
    if(!art)return;const r=camera,w=r.width,h=r.height, nodes=[], links=[];
    const captions=kind==="flow"?["开始","判断","执行"]:["输入","网关","服务"];
    for(let i=0;i<3;i++){
        const x=r.x+w*(.12+i*.28),y=r.y+h*.42,b=point(x+w*.2,y+h*.13);
        const item=createShape(kind==="flow" && i===1?"diamond":"roundrect",point(x,y),b);
        const group=shape("g",{"data-desk-group":"1","data-desk-name":captions[i],"data-desk-resize":"frame",id:uid()});
        const c=point((x+b.x)/2,(y+b.y)/2),t=createShape("text",c,c);setAttrs(t,{"text-anchor":"middle","dominant-baseline":"central","font-size":h*.039});t.textContent=captions[i];
        group.append(item,t);model.documentElement.append(group);nodes.push(group);
        if(i){const line=createShape("arrow",c,c);bindSite(line,"start",{n:nodes[i-1],side:"e"});bindSite(line,"end",{n:group,side:"w"});links.push(line);}
    }
    nodes[0].before(...links);selected=nodes;editDone();
}
async function insertImage(data){
    if(!art || raw || !/^data:image\/(png|jpeg|gif|webp);base64,/.test(data))return;
    const doc=model, img=new Image();img.src=data;await img.decode();if(doc!==model)return;
    const w=Math.min(camera.width*.5,camera.height*.5*img.naturalWidth/img.naturalHeight),h=w*img.naturalHeight/img.naturalWidth,c=imagePoint || boxCenter(camera);
    const n=shape("image",{x:c.x-w/2,y:c.y-h/2,width:w,height:h,href:data});model.documentElement.append(n);selected=[n];editDone();
}
function exportArt(kind) {
    if(!art)return;
    finishText(true);
    // Export the same trimmed shafts shown in the preview of an older drawing,
    // without sending an edit or changing the undo history.
    syncArrowShafts(true);
    post({kind:"exportArtwork",format:kind,source:serialize()});
}
function reverseConnector(){
    for(const n of selected){
        const v=preview.get(n),pair=ends(v);if(!pair)continue;
        if(n.localName==="polyline" && !isElbow(n))writeVertices(n,wireVertices(v).reverse());
        else writeEnds(n,pair[1],pair[0]);
        for(const label of (connectionIndex ??= indexConnections()).labels.get(n) || [])
            setChangedAttribute(label,wireLabelPositionKey,round(1-wireLabelPosition(label)));
        for(const suffix of ["","-port","-offset"]){
            const sk="data-desk-start"+suffix,ek="data-desk-end"+suffix,start=n.getAttribute(sk),end=n.getAttribute(ek);
            end?n.setAttribute(sk,end):n.removeAttribute(sk);start?n.setAttribute(ek,start):n.removeAttribute(ek);
        }
    }editDone();
}
function resetBend(){
    for(const n of selected){
        const pair=ends(preview.get(n));if(!pair)continue;
        if(n.localName==="polyline" && !isElbow(n))writeVertices(n,pair);
        else if(n.hasAttribute("data-desk-bend")){
            n.removeAttribute("data-desk-bend");writeEnds(n,...pair);
        }
    }
    editDone();
}
function canvasCommand(key){
    if(!art)return;
    if(key==="find"){findIdx=0;$("findDialog").showModal();$("findValue").focus();return;}
    if(key==="size"){openViewBox();return;}
    if(["svg","png","pdf"].includes(key)){exportArt(key);return;}
    const nodes=key==="crop"?objects().filter(n=>!n.closest('[display="none"]') && (n.localName!=="g" || n.matches(textBoxSelector))):selected;
    if(!nodes.length)return;
    const r=union(nodes.map(bounds)),a=inRoot(point(r.x,r.y)),b=inRoot(point(r.right,r.bottom)),pad=Math.max(b.x-a.x,b.y-a.y)*.04 || 1;
    const box=new DOMRect(a.x-pad,a.y-pad,Math.max(1,b.x-a.x)+2*pad,Math.max(1,b.y-a.y)+2*pad);
    if(key==="fitSelected"){camera=box;viewCamera();}
    else applyViewBox([box.x,box.y,box.width,box.height].map(round),true);
}
let findIdx=0;
function textRuns(){
    const needle=$("findValue").value;if(!needle)return [];
    const runs=[];
    for(const text of model.documentElement.querySelectorAll("text")){
        if(text.closest(resources) || locked(text))continue;
        if(plainLabel(text)){
            if(labelValue(text).includes(needle))runs.push({text});
        }else{
            for(const node of labelRuns(text))if(node.data.includes(needle))runs.push({text,node});
        }
    }
    return runs;
}
$("findValue").oninput=()=>{findIdx=0;$("findCount").textContent=textRuns().length+" 个匹配文本段";};
$("findNext").onclick=()=>{const runs=textRuns();if(!runs.length)return;
    choose([runs[findIdx++ % runs.length].text]);canvasCommand("fitSelected");$("findDialog").close();};
$("findClose").onclick=()=>$("findDialog").close();
$("findForm").onsubmit=e=>{e.preventDefault();const runs=textRuns();
    const replace=value=>value.split($("findValue").value).join($("replaceValue").value);
    for(const {text,node} of runs){
        if(node)node.data=replace(node.data);
        else writeLabel(text,replace(labelValue(text)));
    }
    if(runs.length)editDone();$("findDialog").close();
};
function mode(showRaw){
    cancelDiagramGesture();
    finishText(true);end(null);raw=showRaw;
    $("canvasMode").setAttribute("aria-pressed",!raw);$("sourceMode").setAttribute("aria-pressed",raw);
    dismissMenu();$("workarea").hidden=$("showPanel").hidden=$("tools").hidden=$("foot").hidden=raw;$("xml").hidden=!raw;
    if(raw){$("xml").value=source;$("xml").focus();}else loadModel(false);
}
$("canvasMode").onclick=()=>mode(false);$("sourceMode").onclick=()=>mode(true);
$("xml").oninput=()=>{if($("xml").value!==source){remember(past,source);future.length=0;send($("xml").value);$("undo").disabled=false;$("redo").disabled=true;}};
$("undo").onclick=()=>history(past,future);$("redo").onclick=()=>history(future,past);
globalThis.installDeskToolbarHints?.($("bar"));
$("minus").onclick=()=>zoom(1/1.25);$("plus").onclick=()=>zoom(1.25);$("fit").onclick=()=>{if(art){camera=baseBox;viewCamera();}};
$("snap").onclick=()=>{snapping=!snapping;$("snap").setAttribute("aria-pressed",snapping);};$("snap").setAttribute("aria-pressed","true");
document.addEventListener("keydown",e=>{
    if(e.isComposing || !$("context").hidden || $("vectorDialog").open || $("stencilDialog").open)return; const k=e.key.toLowerCase(),cmd=e.metaKey || e.ctrlKey;
    if(cmd && k==="s"){finishText(true);post({kind:"save"});e.preventDefault();return;}
    if(raw || !art || $("findDialog").open || $("geometry").open || e.target.closest("input,textarea,select"))return;
    if(e.target.closest("#panel, #bar, #foot, #stencils, #quickLinks") && (k.startsWith("arrow") || ["tab","enter"," "].includes(k)))return;
    if(cmd && !e.altKey && !e.shiftKey && k==="f"){e.preventDefault();canvasCommand("find");return;}
    if(cmd && !e.altKey && ["BracketLeft","BracketRight"].includes(e.code)){
        e.preventDefault();
        runAction(e.code==="BracketRight"?(e.shiftKey?"front":"forward"):(e.shiftKey?"back":"backward"));
        return;
    }
    if(cmd && ["z","y","d","g","a","c","x","v"].includes(k)){
        e.preventDefault();
        if(k==="z" || k==="y")k==="y" || e.shiftKey?history(future,past):history(past,future);
        else if(k==="a")choose(selectionUnits());
        else if(k==="g")runAction(e.shiftKey?"ungroup":"group");
        else if(e.altKey && k==="c")takeStyle();else if(e.altKey && k==="v")applyStyle(selected);
        else runAction({d:"duplicate",c:"copy",x:"cut",v:"paste"}[k]);
    }else if(k==="escape"){end(null);repeatTool=false;painting=false;setTool("select");choose([]);showSite(null);dismissMenu();}
    else if(k==="delete" || k==="backspace"){e.preventDefault();runAction("remove");}
    else if(k===" "){e.preventDefault();space=true;surface.style.cursor="grab";}
    else if(k.startsWith("arrow") && e.altKey && e.shiftKey){e.preventDefault();cloneConnected(({arrowleft:"w",arrowright:"e",arrowup:"n",arrowdown:"s"})[k]);}
    else if(k.startsWith("arrow") && selected.length){
        const dirs={arrowleft:[-1,0],arrowright:[1,0],arrowup:[0,-1],arrowdown:[0,1]},v=dirs[k];if(!v)return;e.preventDefault();
        const m=art.getScreenCTM(),step=e.shiftKey?10:1;
        const states=containerMoveNodes(selected).map(transformState).filter(Boolean),delta=translate(v[0]*step*m.a,v[1]*step*m.d);
        for(const state of states)transform(state,delta,true);
        updateConnections(true,affectedConnections(states.map(state=>state.n)));commit();
    }else if(k==="tab" && !cmd && !e.altKey && e.target===surface){
        const all=selectionUnits();if(!all.length)return;e.preventDefault();
        const i=all.indexOf(selectionUnit(selected.at(-1)));
        const next=i<0?(e.shiftKey?all.length-1:0):(i+(e.shiftKey?-1:1)+all.length)%all.length;
        choose([all[next]]);
    }else if(k==="enter" && selected.length===1){e.preventDefault();beginLabel(selected[0]);}
    else if(!cmd && ["v","r","o","l","t"].includes(k))setTool({v:"select",r:"rect",o:"ellipse",l:"arrow",t:"text"}[k]);
});
document.addEventListener("keyup",e=>{if(e.key===" "){space=false;surface.style.cursor=tool==="select"?"default":"crosshair";}});
window.addEventListener("blur",()=>{space=false;});
frame.addEventListener("load",()=>{if(!raw && model)paint();});
new ResizeObserver(()=>{portIndex=null;overlay();}).observe(frame);
new ResizeObserver(() => {
    const {x, y, width, height} = wheelStage.getBoundingClientRect();
    post({kind:"wheelBounds", rect:[x, y, width, height]});
}).observe(wheelStage);
globalThis.svgDesk={
    load(value,revision){version=revision;source=value;if(raw)$("xml").value=value;past.length=future.length=0;loadModel(true);},
    panFromWheel(distance, x, y){
        if (!raw && !suspended && wheelStage.contains(document.elementFromPoint(x, y))) {
            panCanvasFromWheel(distance, 0);
        }
    },
    setVisible(visible){
        if(suspended===!visible)return;
        if(visible){
            suspended=false;
            if(!raw && model)paint();
            if(!$("stencils").hidden)post({kind:"stencils"});
        }else{
            cancelDiagramGesture();
            finishText(true);
            end(null);
            dismissMenu();
            suspended=true;
            art=null;preview=new WeakMap();original=new WeakMap();
            portIndex=null;connectionIndex=null;layerTree=null;
            frame.contentDocument?.body.replaceChildren();
            overlay();
        }
    },
    appearance(scale,size,dark){document.documentElement.classList.toggle("dark",dark);document.documentElement.style.fontSize=13*scale+"px";document.documentElement.style.setProperty("--editor-scale",scale);$("xml").style.fontSize=size+"px";},
    applySampledColor(id,color){applySampledColor(id,color);},
    setFigurePath(value){linkedFigurePath=value;},
    paste:pasteSVG,image:insertImage,
    finishText(){finishText(true);}
};
