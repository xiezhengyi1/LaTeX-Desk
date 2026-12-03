// Line spans keep labels editable in other SVG readers. A soft wrap remembers
// the whitespace it displaced so that resizing can reconstruct the paragraph.
function managedLabel(n){return n?.matches('text[data-desk-lines="1"]');}
function plainLabel(n){
    return n?.matches("text") && (managedLabel(n) || !n.querySelector(":scope > :not(title,desc)"));
}
function labelValue(n){
    if(managedLabel(n))return [...n.children].filter(s=>s.hasAttribute("data-desk-line"))
        .map(s=>(s.getAttribute("data-desk-line")==="hard"?"\n":s.getAttribute("data-desk-gap") || "")+s.textContent).join("");
    if(n.matches("text,tspan"))return [...n.childNodes].filter(c=>!c.matches?.("title,desc")).map(c=>c.textContent).join("");
    return n.textContent;
}
const wordSegments=new Intl.Segmenter(undefined,{granularity:"word"});
const graphemes=new Intl.Segmenter(undefined,{granularity:"grapheme"});
function breakLabel(value,width,view){
    const lines=[];
    const probe=width>0 && view?.isConnected?view.cloneNode(false):null;
    if(probe){
        probe.removeAttribute("textLength");probe.removeAttribute("lengthAdjust");
        probe.style.visibility="hidden";view.after(probe);
    }
    const lengths=new Map();
    function fits(str){
        if(!lengths.has(str)){probe.textContent=str;lengths.set(str,probe.getComputedTextLength());}
        return lengths.get(str)<=width;
    }
    try{
        for(const paragraph of value.split("\n")){
            let line={kind:lines.length?"hard":"first",gap:"",text:""};
            if(!probe || fits(paragraph)){line.text=paragraph;lines.push(line);continue;}
            let spaces="";
            function next(gap){lines.push(line);line={kind:"soft",gap,text:""};}
            for(const {segment} of wordSegments.segment(paragraph)){
                if(/^\s+$/u.test(segment)){spaces+=segment;continue;}
                if(line.text && !fits(line.text+spaces+segment)){next(spaces);spaces="";}
                line.text+=spaces;spaces="";
                if(fits(line.text+segment)){line.text+=segment;continue;}
                for(const {segment:char} of graphemes.segment(segment)){
                    if(line.text && !fits(line.text+char))next("");
                    line.text+=char;
                }
            }
            line.text+=spaces;lines.push(line);
        }
    }finally{probe?.remove();}
    return lines;
}
function positionLines(n){
    if(!managedLabel(n))return;
    const spans=[...n.querySelectorAll(":scope > tspan[data-desk-line]")];
    const vertical=n.getAttribute("data-desk-valign") ||
        ((n.style.dominantBaseline || n.getAttribute("dominant-baseline"))==="central"?"middle":"top");
    const offset=vertical==="bottom"?spans.length-1:vertical==="middle"?(spans.length-1)/2:0;
    const spacing=Number(n.getAttribute("data-desk-leading")) || 1.2;
    spans.forEach((span,i)=>setAttrs(span,{x:n.getAttribute("x") || 0,y:n.getAttribute("y") || 0,dy:round((i-offset)*spacing)+"em"}));
}
function writeLabel(n,value){
    const view=preview.get(n);
    if(n.matches("text,tspan")){
        for(const k of ["x","y","dx","dy"]){
            const values=n.getAttribute(k)?.trim().split(/[ ,]+/);
            if(values?.length>1)n.setAttribute(k,values[0]);
        }
    }
    const width=Number(n.getAttribute("data-desk-wrap-width")) || 0;
    const multiline=plainLabel(n) && (value.includes("\n") || width>0);
    const metadata=[...n.children].filter(c=>c.matches("title,desc"));
    if(multiline){
        const lines=breakLabel(value,width,view);
        const spans=lines.map(line=>{
            const s=shape("tspan",{"data-desk-line":line.kind});
            if(line.gap)s.setAttribute("data-desk-gap",line.gap);
            s.setAttributeNS("http://www.w3.org/XML/1998/namespace","xml:space","preserve");
            s.textContent=line.text;return s;
        });
        n.setAttribute("data-desk-lines","1");n.replaceChildren(...metadata,...spans);positionLines(n);
    }else{
        n.removeAttribute("data-desk-lines");n.replaceChildren(...metadata,n.ownerDocument.createTextNode(value));
    }
    // Update only the edited label while the user is typing.
    if(view){
        const updated=view.ownerDocument.importNode(n,true);view.replaceWith(updated);
        preview.set(n,updated);original.set(updated,n);
        const children=updated.querySelectorAll("*");
        n.querySelectorAll("*").forEach((child,i)=>{preview.set(child,children[i]);original.set(children[i],child);});
    }
}
function fitTextInput(){
    const input=$("inline");
    input.style.height="auto";
    input.style.height=Math.min(Math.max(32,surface.clientHeight*.45),input.scrollHeight+2)+"px";
}
