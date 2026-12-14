// Line spans keep labels editable in other SVG readers. A soft wrap remembers
// the whitespace it displaced so that resizing can reconstruct the paragraph.
function managedLabel(n){return n?.matches('text[data-desk-lines="1"]');}
function plainLabel(n){
    return n?.matches("text") && (managedLabel(n) || !n.querySelector(":scope > :not(title,desc)"));
}
function labelValue(n){
    if(managedLabel(n))return [...n.children].filter(s=>s.hasAttribute("data-desk-line"))
        .map(s=>(s.getAttribute("data-desk-line")==="hard"?"\n":s.getAttribute("data-desk-gap") || "")+s.textContent).join("");
    if(n.matches("text,tspan,textPath"))return [...n.childNodes].filter(c=>!c.matches?.("title,desc")).map(c=>c.textContent).join("");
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
    if(n.matches("text,tspan,textPath")){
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
    syncLabelBackground(n.closest("text") || n);
}

const textBoxSelector = 'g[data-desk-text-box="1"]';
function labelBackground(text) {
    const owner = text.parentElement;
    return owner?.matches(textBoxSelector) ? owner.querySelector(":scope > rect[data-desk-text-background]") : null;
}
function syncLabelBackground(text, write = true) {
    const background = labelBackground(text);
    const label = preview.get(text), rectangle = background && preview.get(background);
    if (!label || !rectangle || rectangle.getAttribute("display") === "none" || !label.getClientRects().length) return;
    const parent = rectangle.parentElement.getScreenCTM(), transform = label.getScreenCTM();
    if (!parent || !transform) return;
    const matrix = parent.inverse().multiply(transform);
    const coefficients = ["a","b","c","d","e","f"].map(key => round(matrix[key]));
    if (!coefficients.every(Number.isFinite)) return;
    const { x, y, width, height } = label.getBBox();
    const size = parseFloat(frame.contentWindow.getComputedStyle(label).fontSize) || 12;
    const attrs = {
        x: round(x - size * .24), y: round(y - size * .12),
        width: round(width + size * .48), height: round(height + size * .24),
        transform: "matrix(" + coefficients.join(" ") + ")"
    };
    setAttrs(rectangle, attrs);
    if (write) setAttrs(background, attrs);
}

// The focused field provides keyboard input and IME. The visible text, selection,
// and caret stay on the artwork, using the layout of the actual rendered label.
const textInput = $("inline");
let labelEdit = null;

function labelLines(view) {
    if (!managedLabel(view)) return [{ view, start: 0, end: textInput.value.length }];
    let offset = 0;
    return [...view.querySelectorAll(":scope > tspan[data-desk-line]")].map(span => {
        offset += span.getAttribute("data-desk-line") === "hard" ? 1 : (span.getAttribute("data-desk-gap") || "").length;
        const start = offset;
        offset += span.textContent.length;
        return { view: span, start, end: offset };
    });
}

function labelEdge(line, offset, end = false) {
    const { view, start } = line;
    const index = offset - start;
    if (view.namespaceURI !== ns) {
        const run = view.firstChild;
        let rect = view.getBoundingClientRect();
        if (run?.nodeType === Node.TEXT_NODE && index <= run.length) {
            const range = view.ownerDocument.createRange();
            range.setStart(run, index);
            range.collapse(true);
            rect = range.getBoundingClientRect();
        }
        return [point(rect.x, rect.y), point(rect.x, rect.bottom)];
    }

    const matrix = view.getScreenCTM();
    const length = view.getNumberOfChars();
    let top, bottom;
    if (length) {
        const trailing = end || index >= length;
        const character = Math.max(0, Math.min(length - 1, trailing ? index - 1 : index));
        const position = trailing ? view.getEndPositionOfChar(character) : view.getStartPositionOfChar(character);
        const cell = view.getExtentOfChar(character);
        top = point(position.x, cell.y);
        bottom = point(position.x, cell.y + cell.height);
    } else {
        const text = view.closest("text");
        const length = (element, key) => {
            const list = element?.[key]?.baseVal;
            return list?.numberOfItems ? list.getItem(0).value : undefined;
        };
        const coordinate = key => length(view, key) ?? length(text, key) ?? 0;
        const style = frame.contentWindow.getComputedStyle(view);
        const size = parseFloat(style.fontSize) || 12;
        const baseline = { central: .5, middle: .5, "text-before-edge": 0, "text-after-edge": 1 }[style.dominantBaseline] ?? .8;
        const x = coordinate("x") + coordinate("dx"), y = coordinate("y") + coordinate("dy") - baseline * size;
        top = point(x, y);
        bottom = point(x, y + size);
    }
    return [top.matrixTransform(matrix), bottom.matrixTransform(matrix)];
}

function labelOffsetAt(at, lines) {
    let closest = { distance: Infinity, offset: 0 };
    for (const line of lines) {
        const offsets = [...graphemes.segment(textInput.value.slice(line.start, line.end))].map(part => line.start + part.index);
        offsets.push(line.end);
        for (const offset of offsets) {
            const [a, b] = labelEdge(line, offset);
            const x = b.x - a.x, y = b.y - a.y;
            const t = Math.max(0, Math.min(1, ((at.x-a.x)*x + (at.y-a.y)*y) / (x*x+y*y || 1)));
            const distance = Math.hypot(at.x - a.x - x*t, at.y - a.y - y*t);
            if (distance < closest.distance) closest = { distance, offset };
        }
    }
    return closest.offset;
}

const svgPoint = p => `${p.x} ${p.y}`;
function updateLabelCursor() {
    const view = labelEdit && preview.get(labelEdit.node);
    $("textEditing").toggleAttribute("hidden", !view);
    if (!view) return;
    const lines = labelLines(view);
    const { selectionStart: start, selectionEnd: end, selectionDirection: direction } = textInput;
    const offset = direction === "backward" ? start : end;
    const row = lines.findLast(line => line.start <= offset) || lines[0];
    const [a, b] = labelEdge(row, offset);
    textInput.style.left = `${Math.max(0, Math.min(surface.clientWidth - 1, a.x))}px`;
    textInput.style.top = `${Math.max(0, Math.min(surface.clientHeight - 1, a.y))}px`;
    textInput.style.height = `${Math.max(1, Math.hypot(b.x - a.x, b.y - a.y))}px`;
    setChangedAttribute($("textCaret"), "d", start === end ? `M${svgPoint(a)}L${svgPoint(b)}` : "");
    const marks = [];
    if (start !== end) for (const line of lines) {
        const from = Math.max(line.start, start), to = Math.min(line.end, end);
        if (from >= to) continue;
        if (line.view.namespaceURI !== ns && line.view.firstChild?.nodeType === Node.TEXT_NODE) {
            const run = line.view.firstChild;
            const range = line.view.ownerDocument.createRange();
            range.setStart(run, Math.min(from, run.length));
            range.setEnd(run, Math.min(to, run.length));
            for (const r of range.getClientRects()) marks.push(`M${r.x} ${r.y}h${r.width}v${r.height}h${-r.width}Z`);
        } else {
            const [left, leftBottom] = labelEdge(line, from), [right, rightBottom] = labelEdge(line, to, true);
            marks.push(`M${svgPoint(left)}L${svgPoint(right)}L${svgPoint(rightBottom)}L${svgPoint(leftBottom)}Z`);
        }
    }
    setChangedAttribute($("textHighlight"), "d", marks.join(""));
}

function selectLabelText(anchor, head = anchor) {
    textInput.setSelectionRange(Math.min(anchor,head), Math.max(anchor,head), head < anchor ? "backward" : "forward");
    updateLabelCursor();
}

function editText(node, { at, selectAll = false } = {}) {
    node = node.closest('text[data-desk-lines="1"]') || node;
    if (node.childElementCount && !plainLabel(node)) {
        node = [...node.querySelectorAll("tspan,textPath")].find(part => !part.childElementCount);
    }
    if (!node || locked(node) || !preview.has(node)) return;
    if (labelEdit?.node !== node) {
        finishText(true);
        labelEdit = { node, before: source, pointer: null };
        textInput.hidden = false;
        textInput.value = labelValue(node);
        surface.setAttribute("data-text-editing", "");
        textInput.focus({ preventScroll: true });
    }
    const offset = at ? labelOffsetAt(at, labelLines(preview.get(node))) : textInput.value.length;
    selectLabelText(selectAll ? 0 : offset, selectAll ? textInput.value.length : offset);
    overlay();
}

function beginLabelSelection(event) {
    const view = labelEdit && preview.get(labelEdit.node);
    if (!view || event.button !== 0 || space || event.metaKey || event.altKey) return false;
    const at = screenPoint(event), r = view.getBoundingClientRect();
    if (at.x < r.left-5 || at.x > r.right+5 || at.y < r.top-5 || at.y > r.bottom+5) return false;
    const offset = labelOffsetAt(at, labelLines(view));
    const anchor = event.shiftKey ? (textInput.selectionDirection === "backward" ? textInput.selectionEnd : textInput.selectionStart) : offset;
    labelEdit.pointer = { id: event.pointerId, anchor };
    event.preventDefault();
    if (event.isTrusted) surface.setPointerCapture(event.pointerId);
    selectLabelText(anchor, offset);
    return true;
}
function moveLabelSelection(event) {
    const pointer = labelEdit?.pointer;
    if (!pointer || pointer.id !== event.pointerId) return false;
    selectLabelText(pointer.anchor, labelOffsetAt(screenPoint(event), labelLines(preview.get(labelEdit.node))));
    return true;
}
function endLabelSelection(event) {
    if (!labelEdit?.pointer || event && labelEdit.pointer.id !== event.pointerId) return false;
    labelEdit.pointer = null;
    return true;
}

function syncLabelInput() {
    if (!labelEdit) return;
    const { node } = labelEdit;
    const value = plainLabel(node) ? textInput.value : textInput.value.replaceAll("\n", " ");
    if (labelValue(node) !== value) {
        writeLabel(node, value);
        refreshLabelFallback(node);
        layerTree = null;
        updateConnections(true, affectedConnections([node]));
        send(serialize());
        syncUI();
    } else updateLabelCursor();
}
function resetLabelEditor() {
    labelEdit = null;
    textInput.hidden = true;
    surface.removeAttribute("data-text-editing");
    $("textEditing").setAttribute("hidden", "");
}
function finishText(save) {
    if (!labelEdit) return;
    const { before } = labelEdit;
    if (save) syncLabelInput();
    resetLabelEditor();
    if (before === source) { overlay(); return; }
    if (save) {
        remember(past, before);
        future.length = 0;
        syncUI();
    } else {
        send(before);
        loadModel(false);
    }
}
textInput.oninput = syncLabelInput;
textInput.onblur = () => finishText(true);
textInput.onselect = updateLabelCursor;
document.addEventListener("selectionchange", () => {
    if (document.activeElement === textInput) updateLabelCursor();
});
textInput.onkeydown = event => {
    if (!labelEdit || event.isComposing) return;
    if (event.key === "Escape" || event.key === "Enter" && !(event.shiftKey && plainLabel(labelEdit.node))) {
        event.preventDefault();
        event.stopPropagation();
        finishText(event.key === "Enter");
        surface.focus({ preventScroll: true });
    }
};
