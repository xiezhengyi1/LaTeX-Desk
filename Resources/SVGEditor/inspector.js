function showPanel(kind) {
    $("panel").hidden=!kind;
    showLayers=kind==="layers";
    $("properties").hidden=showLayers;
    $("layers").hidden=!showLayers;
    $("propertiesTab").setAttribute("aria-pressed",kind==="properties");
    $("layersTab").setAttribute("aria-pressed",showLayers);
    $("showPanel").setAttribute("aria-pressed",!!kind);
    syncUI();
}
$("propertiesTab").onclick=()=>showPanel("properties");
$("layersTab").onclick=()=>showPanel("layers");
$("panelClose").onclick=()=>showPanel(null);
$("showPanel").onclick=()=>showPanel($("panel").hidden?"properties":null);

const dimensions=["x","y","width","height"];
function selectionBox() {
    const r=union(selected.map(bounds));
    const a=inRoot(point(r.x,r.y)), b=inRoot(point(r.right,r.bottom));
    return new DOMRect(a.x,a.y,b.x-a.x,b.y-a.y);
}
for(const [i,key] of dimensions.entries()){
    const label=document.createElement("label"), input=document.createElement("input");
    label.textContent=["X","Y","宽度","高度"][i];
    input.type="number";input.step="any";input.id="property-"+key;if(i>=2)input.min="0";
    label.append(input);$("insGeometry").append(label);
    input.onchange=()=>{
        if(!selected.length || !input.value || !input.validity.valid)return;
        const box=selectionBox(), delta=Number(input.value)-box[key], m=art.getScreenCTM();
        if(Math.abs(delta)<1e-7)return;
        let change;
        if(i<2)change=translate(i===0?delta*m.a:0,i===1?delta*m.d:0);
        else {
            if(!box[key])return;
            const c=point(box.x,box.y).matrixTransform(m), scale=Number(input.value)/box[key];
            if(scale<=0){syncProperties();return;}
            change=around(c,new DOMMatrix().scale(i===2?scale:1,i===3?scale:1));
        }
        const states=i<2?selected.map(transformState).filter(Boolean):resizeStates(selected);
        applyArrangement(states.map(state=>({state,matrix:change})));
        if(i>=2)indicateSizeAlignment(i===2?"x":"y");
    };
}
$("resizeMode").onchange=e=>{
    if(selected.length!==1 || !frameMembers(selected[0]))return;
    selected[0].setAttribute("data-desk-resize",e.target.value);
    editDone();
};
function rgbHex(css){
    const rgb=css.match(/^rgba?\(\s*(\d+),\s*(\d+),\s*(\d+)/);
    return rgb?"#"+rgb.slice(1,4).map(n=>Number(n).toString(16).padStart(2,"0")).join(""):"#000000";
}
const colorFields=["fill","stroke","textColor","textBackground"];
let colorRequest=null,colorRequestID=0;
for(const field of colorFields){
    const input=$(field),label=document.querySelector(`label[for="${field}"]`).textContent;
    const pick=document.createElement("button");
    pick.type="button";pick.className="sample-color";
    pick.title=pick.ariaLabel="拾取"+label;
    pick.innerHTML='<svg viewBox="0 0 24 24" aria-hidden="true"><path d="m14 5 5 5m-2.5-2.5 2.9-2.9a1.4 1.4 0 0 0-2-2l-2.9 2.9M13 6l-8 8v4h4l8-8M5 18l-2 2"/></svg>';
    pick.onclick=()=>{
        colorRequest={id:++colorRequestID,field,model,selection:[...selected],label:currentLabel};
        post({kind:"sampleColor",id:colorRequest.id});
    };
    input.after(pick);
}
function applySampledColor(id,color) {
    if(colorRequest?.id!==id)return;
    const request=colorRequest;
    colorRequest=null;
    if(raw || suspended || request.model!==model || request.selection.length!==selected.length ||
        !request.selection.every((node,i)=>node===selected[i]) ||
        (request.field.startsWith("text") && request.label!==currentLabel) || !/^#[0-9a-f]{6}$/i.test(color || ""))return;
    const input=$(request.field);
    input.value=color;
    input.dispatchEvent(new Event("change",{bubbles:true}));
}
for(const side of arrowEnds){
    const style=$("arrow-style-"+side),size=$("arrow-size-"+side);
    for(const [kind,label] of [["","混合"],["none","无"],...Object.entries(arrowStyles).map(([key,design])=>[key,design.label]),["custom","原 SVG 样式"]]){
        const option=new Option(label,kind);
        option.disabled=!kind || kind==="custom";
        style.add(option);
    }
    style.onchange=()=>changeArrow(side,{kind:style.value});
    size.onchange=()=>{
        if(size.validity.valid && size.value)changeArrow(side,{size:Number(size.value)});
        else syncArrowFields();
    };
    $("arrow-smaller-"+side).onclick=()=>changeArrow(side,{scale:1/1.1});
    $("arrow-larger-"+side).onclick=()=>changeArrow(side,{scale:1.1});
}
function syncArrowFields(){
    const styles=$("lineEnds");
    styles.hidden=!selected.length || !selected.every(isLine);
    if(styles.hidden)return;
    const routes = selected.map(wireRoute);
    $("routing").disabled = selected.some(n => !ends(preview.get(n)));
    $("routing").value = routes.every(route => route === routes[0]) ? routes[0] : "";
    $("autoRoute").disabled = !selected.some(n => n.hasAttribute("data-desk-start") || n.hasAttribute("data-desk-end"));
    for(const side of arrowEnds){
        const values=selected.map(n=>arrowAt(n,side)),first=values[0];
        const style=$("arrow-style-"+side),size=$("arrow-size-"+side);
        style.value=values.every(value=>value.kind===first.kind)?first.kind:"";
        const enabled=values.filter(value=>value.kind!=="none" && (value.kind!=="custom" || value.definition));
        size.disabled=$("arrow-smaller-"+side).disabled=$("arrow-larger-"+side).disabled=!enabled.length;
        size.placeholder=enabled.length?"混合":"—";
        size.value=enabled.length && enabled.every(value=>value.size===enabled[0].size)?enabled[0].size:"";
    }
}
let currentLabel=null, activeRun=null;
function labelRuns(t){
    if(plainLabel(t))return [];
    const runs=[],walk=model.createTreeWalker(t,NodeFilter.SHOW_TEXT);
    while(walk.nextNode()){
        const node=walk.currentNode;
        if(!node.parentElement.closest("title,desc") && (node===activeRun || node.data.trim() || !node.parentElement.childElementCount))runs.push(node);
    }
    return runs;
}
function labelNodes(n){
    if(!n)return [];
    if(n.matches("text"))return [n];
    const {labels}=connectionIndex ??= indexConnections();
    return [...new Set([...n.querySelectorAll("text"),...(labels.get(n) || [])])].filter(t=>!locked(t) && !t.closest(resources));
}
function labelFrame(t){
    const item=t.closest(textBoxSelector) || t, owner=item.parentElement;
    if(owner.localName!=="g")return null;
    const members=[...owner.children].filter(e=>e!==item && e.matches(tags) && !e.matches("text") && preview.has(e));
    if(!members.length)return null;
    const r=union(members.map(bounds)),inv=preview.get(t).getScreenCTM()?.inverse();
    if(!inv)return null;
    return rectBetween(point(r.x,r.y).matrixTransform(inv),point(r.right,r.bottom).matrixTransform(inv));
}
function syncProperties(){
    const n=selected.length===1?selected[0]:null;
    $("propertyTitle").textContent=n?caption(n):selected.length?selected.length+" 个对象":"请选择画布上的对象";
    $("propertyFields").hidden=!selected.length;if(!selected.length)return;
    $("objectXML").disabled=!n;
    $("resizeOptions").hidden=!frameMembers(n);
    $("resizeMode").value=n?.getAttribute("data-desk-resize")==="frame"?"frame":"scale";
    const box=selectionBox();for(const key of dimensions)$("property-"+key).value=round(box[key]);
    const css=frame.contentWindow.getComputedStyle(preview.get(selected[0]));
    const body=frame.contentWindow.getComputedStyle(preview.get(styleTargets(selected[0],"fill")[0]));
    $("fill").value=rgbHex(body.fill);$("stroke").value=rgbHex(body.stroke);
    $("pen").value=parseFloat(body.strokeWidth) || 0;
    syncArrowFields();
    const pattern=originalDash(preview.get(styleTargets(selected[0],"fill")[0]),body).replaceAll("px","").split(/[ ,]+/).join(" ");
    $("dash").value=pattern==="none"?"":pattern;
    $("alpha").value=Math.round(parseFloat(css.opacity)*100);
    const labels=labelNodes(n);
    if(!labels.includes(currentLabel))currentLabel=labels[0] || null;
    const select=$("textTarget");select.replaceChildren();
    labels.forEach((t,i)=>select.add(new Option(t.textContent.slice(0,45),String(i),false,t===currentLabel)));
    $("whichLabel").hidden=labels.length<=1;
    $("labelStyle").hidden=!currentLabel;
    $("addLabel").hidden=!!currentLabel || !n || n.matches("image,use,switch,foreignObject");
    if(!currentLabel)return;
    const t=currentLabel,style=frame.contentWindow.getComputedStyle(preview.get(t));
    $("lineLabelPositionField").hidden=!labelWire(t);
    $("lineLabelPosition").value=round(100*wireLabelPosition(t));
    const runs=labelRuns(t);
    if(!runs.includes(activeRun))activeRun=runs[0] || null;
    const runPicker=$("textRun");runPicker.replaceChildren();
    runs.forEach((r,i)=>runPicker.add(new Option(r.data.slice(0,45),String(i),false,r===activeRun)));
    $("runChoice").hidden=runs.length<2;
    const content=activeRun?activeRun.data:labelValue(t);
    if($("labelContent").value!==content)$("labelContent").value=content;
    $("wrapField").hidden=$("leadingField").hidden=!plainLabel(t);
    $("wrapWidth").value=t.getAttribute("data-desk-wrap-width") || "";
    $("lineSpacing").value=t.getAttribute("data-desk-leading") || "1.2";
    $("family").value=style.fontFamily.replaceAll('"','');
    $("fontSize").value=parseFloat(style.fontSize);$("textColor").value=rgbHex(style.fill);
    const background=labelBackground(t);
    $("textBackground").value=background?.getAttribute("fill") || "#ffffff";
    $("clearTextBackground").disabled=!background || background.getAttribute("display")==="none";
    $("bold").setAttribute("aria-pressed",parseInt(style.fontWeight)>=600 || style.fontWeight==="bold");
    $("italic").setAttribute("aria-pressed",style.fontStyle==="italic");
    $("textAlign").value=style.textAnchor || "start";$("textVertical").value=t.getAttribute("data-desk-valign") || "middle";
    $("inset").value=t.getAttribute("data-desk-inset") || 0;
    const hasFrame=!!labelFrame(t);
    for(const id of ["textVertical","inset"])$(id).disabled=!hasFrame;
}
$("textTarget").onchange=e=>{currentLabel=labelNodes(selected[0])[Number(e.target.value)];syncProperties();};
$("lineLabelPosition").onchange=e=>{
    if(!labelWire(currentLabel) || !e.target.value || !e.target.validity.valid)return;
    setWireLabelPosition(currentLabel,Number(e.target.value)/100);editDone();
};
$("addLabel").onclick=()=>beginLabel(selected[0]);
$("alpha").onchange=e=>{if(!e.target.value || !e.target.validity.valid)return;for(const n of selected)n.style.opacity=Number(e.target.value)/100;editDone();};
$("textRun").onchange=e=>{activeRun=labelRuns(currentLabel)[Number(e.target.value)];syncProperties();};
// Native Save can run while this textarea still has focus. Publish each edit
// to the shared source buffer, keeping the whole typing session as one undo.
let editedLabel=null;
function editInspectorContent(e){
    if(!currentLabel)return;
    if(!plainLabel(currentLabel) && !activeRun){
        const leaf=[...currentLabel.querySelectorAll("tspan,textPath")].find(n=>!n.childElementCount) || currentLabel;
        activeRun=model.createTextNode("");leaf.append(activeRun);
    }
    const target=activeRun || currentLabel;
    const value=activeRun?e.target.value.replace(/[\r\n]+/g," "):e.target.value;
    if(value===(activeRun?activeRun.data:labelValue(currentLabel)))return;
    if(editedLabel!==target){remember(past,source);future.length=0;editedLabel=target;}
    if(activeRun){
        activeRun.data=value;paint(false);
        syncLabelBackground(currentLabel);
    }else writeLabel(currentLabel,value);
    layerTree=null;
    updateConnections(true,affectedConnections([currentLabel]));send(serialize());syncUI();
}
$("labelContent").oninput=$("labelContent").onchange=editInspectorContent;
$("labelContent").onblur=()=>{editedLabel=null;};
for(const [field,attribute] of [["wrapWidth","data-desk-wrap-width"],["lineSpacing","data-desk-leading"]]){
    $(field).onchange=e=>{
        const input=e.target;
        if(!plainLabel(currentLabel) || !input.validity.valid)return;
        const value=labelValue(currentLabel);
        if(Number(input.value)>0)currentLabel.setAttribute(attribute,input.value);
        else currentLabel.removeAttribute(attribute);
        writeLabel(currentLabel,value);editDone();
    };
}
function changeType(key,value){
    if(!currentLabel || !value)return;
    currentLabel.style.setProperty(key,value);
    for(const span of currentLabel.querySelectorAll("tspan")){
        if(span.hasAttribute(key) || span.style.getPropertyValue(key))span.style.setProperty(key,value);
    }
    if(currentLabel.hasAttribute("data-desk-wrap-width")){
        preview.get(currentLabel).style.setProperty(key,value);
        writeLabel(currentLabel,labelValue(currentLabel));
    }
    editDone();
}
$("family").onchange=e=>changeType("font-family",e.target.value.trim());
$("fontSize").onchange=e=>{if(e.target.validity.valid && e.target.value)changeType("font-size",e.target.value+"px");};
$("textColor").onchange=e=>changeType("fill",e.target.value);
function changeLabelBackground(color){
    const text=currentLabel;
    if(!text || locked(text))return;
    let background=labelBackground(text);
    if(!background){
        if(!color)return;
        const box=shape("g",{"data-desk-text-box":"1","data-desk-group":"1","data-desk-name":"文本框"});
        background=shape("rect",{"data-desk-text-background":"1",stroke:"none"});
        text.before(box);box.append(background,text);
        selected=selected.map(item=>item===text?box:item);
    }
    if(color){
        background.setAttribute("fill",color);
        background.removeAttribute("display");
    }else background.setAttribute("display","none");
    editDone();
}
$("textBackground").onchange=event=>changeLabelBackground(event.target.value);
$("clearTextBackground").onclick=()=>changeLabelBackground(null);
$("bold").onclick=()=>changeType("font-weight",$("bold").getAttribute("aria-pressed")==="true"?"normal":"bold");
$("italic").onclick=()=>changeType("font-style",$("italic").getAttribute("aria-pressed")==="true"?"normal":"italic");
function positionLabel(){
    const t=currentLabel;if(!t)return;
    const r=labelFrame(t),align=$("textAlign").value,vertical=$("textVertical").value;
    t.style.setProperty("text-anchor",align);
    if(r){
        const pad=Math.min(r.width/2,r.height/2,Math.max(0,Number($("inset").value)));
        const y=vertical==="top"?r.y+pad:vertical==="bottom"?r.bottom-pad:r.y+r.height/2;
        const x=align==="start"?r.x+pad:align==="end"?r.right-pad:r.x+r.width/2;
        setAttrs(t,{x:round(x),y:round(y),"data-desk-valign":vertical,"data-desk-inset":pad});
        t.style.setProperty("dominant-baseline",({top:"text-before-edge",middle:"central",bottom:"text-after-edge"})[vertical]);
    }
    positionLines(t);editDone();
}
for(const id of ["textAlign","textVertical","inset"])$(id).onchange=positionLabel;
