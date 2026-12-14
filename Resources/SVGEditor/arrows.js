// Markers stay on the true endpoints. Trim only the painted stroke, so snapping,
// line labels and edit handles still use the complete, unmodified path.
const shaftKey = "data-desk-shaft";
const shaftProperties = ["stroke-dasharray","stroke-dashoffset"];
const shaftStyles = new WeakMap();

function restoreShaft(node) {
    if (!node.hasAttribute(shaftKey)) return;
    let saved;
    try { saved = JSON.parse(node.getAttribute(shaftKey)); } catch {}
    if (Array.isArray(saved)) shaftProperties.forEach((name,i) => {
        const [value,priority] = Array.isArray(saved[i]) ? saved[i] : [];
        if (value) node.style.setProperty(name,value,priority);
        else node.style.removeProperty(name);
    });
    node.removeAttribute(shaftKey);
}

function originalDash(view,css) {
    return shaftStyles.get(view)?.dash ?? css.strokeDasharray;
}

function headInset(kind,size,stroke) {
    switch (kind) {
    case "triangle": return Math.min(.9*size, Math.max(.4*size, 1.2*stroke));
    case "stealth": return Math.min(.65*size, Math.max(.4*size, 1.2*stroke));
    case "diamond": case "circle": return .45*size;
    case "hollow": return .85*size;
    case "open": return Math.min(.45*size, Math.max(.06*size,stroke-.14*size));
    default: return 0;
    }
}

// Preserve the original phase of patterned lines and finish with a gap longer
// than the path. A negative offset leaves the start clear even with round caps.
function shaftPattern(length, start, end, dash, offset) {
    const limit = length-end, gap = length+start+end+1;
    const empty = {array:"1 "+round(2*gap),offset:-gap};
    if (limit <= start) return empty;
    if (dash === "none" || !dash) return {array:round(limit-start)+" "+round(gap),offset:-start};
    const pattern = dash.replaceAll("px","").split(/[ ,]+/).map(Number);
    if (pattern.some(n=>!Number.isFinite(n) || n<0)) return null;
    if (pattern.length%2) pattern.push(...pattern);
    const cycle = pattern.reduce((a,b)=>a+b,0);
    if (!cycle) return shaftPattern(length,start,end,"none",0);
    // Avoid expanding an imported, extremely dense pattern without bound.
    if (length/cycle*pattern.length>8192) return null;
    let x=start-(((start+offset)%cycle+cycle)%cycle);
    let first, last;
    const runs=[];
    for (let i=0; x<limit; i=(i+2)%pattern.length) {
        const a=Math.max(x,start), b=Math.min(x+pattern[i],limit);
        if (b>a || (pattern[i]===0 && x>=start)) {
            if (first===undefined) first=a;
            else runs.push(round(a-last));
            runs.push(round(b-a));
            last=b;
        }
        x+=pattern[i]+pattern[i+1];
    }
    if (first===undefined) return empty;
    runs.push(round(gap));
    return {array:runs.join(" "),offset:-first};
}

function syncArrowShaft(n,write) {
    const v=preview.get(n);
    if (!v || !v.matches("line,polyline,path")) return;
    // A dash pattern restarts at every subpath. Leave compound artwork untouched.
    if (v.localName==="path" && !/^\s*m[^mz]*$/i.test(v.getAttribute("d") || "")) return;
    let style=shaftStyles.get(v);
    if (!style) {
        restoreShaft(v);
        const css=frame.contentWindow.getComputedStyle(v);
        const stroke=parseFloat(css.strokeWidth) || 1;
        const cap=css.strokeLinecap==="butt"?0:stroke/2;
        const cuts=arrowEnds.map(side=>{
            const {kind,size}=arrowAt(n,side);
            const trim=headInset(kind,size,stroke);
            return trim ? trim+cap : 0;
        });
        style={cuts,dash:css.strokeDasharray,offset:parseFloat(css.strokeDashoffset) || 0,
            saved:JSON.stringify(shaftProperties.map(key=>[v.style.getPropertyValue(key),v.style.getPropertyPriority(key)]))};
        shaftStyles.set(v,style);
    }
    let result;
    if (style.cuts.some(Boolean)) {
        const length=v.getTotalLength();
        const units=parseFloat(v.getAttribute("pathLength")) || length;
        if (length>0) result=shaftPattern(units,style.cuts[0]*units/length,style.cuts[1]*units/length,style.dash,style.offset);
    }
    for (const target of write?[n,v]:[v]) {
        if (!result) { restoreShaft(target); continue; }
        setChangedAttribute(target,shaftKey,style.saved);
        target.style.setProperty("stroke-dasharray",result.array);
        target.style.setProperty("stroke-dashoffset",String(round(result.offset)));
    }
}

function syncArrowShafts(write) {
    for (const n of model.querySelectorAll("[marker-start],[marker-end],[data-desk-shaft],[style*='marker-']")) {
        if (!n.closest(resources)) syncArrowShaft(n,write);
    }
}
