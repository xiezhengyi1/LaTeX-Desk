// Store portable SVG fragments. Keep only the definitions referenced by the selection.
const savedStencils = new Map();

function diagramSelection() {
    const members = new Set(containerMoveNodes(selected));
    const {attached, labels} = connectionIndex ??= indexConnections();
    for (const [wire, sites] of attached) {
        if (sites.every(site => site.target && members.has(selectionUnit(site.target))) &&
            !locked(wire) && visibleOnCanvas(wire)) members.add(wire);
    }
    for (const n of members) {
        for (const t of labels.get(n) || []) {
            if (!locked(t) && visibleOnCanvas(t)) members.add(t.closest(textBoxSelector) || t);
        }
    }
    return outermost([...members]);
}

function stencilFragment() {
    const nodes = diagramSelection();
    const fragment = new DOMParser().parseFromString(clipboardSVG(nodes), "image/svg+xml").documentElement;
    const box = union(nodes.map(bounds));
    const a = inRoot(point(box.left, box.top)), b = inRoot(point(box.right, box.bottom));
    const pad = Math.max(b.x-a.x, b.y-a.y, 1) * .04;
    fragment.setAttribute("viewBox", [a.x-pad, a.y-pad, b.x-a.x+2*pad, b.y-a.y+2*pad].join(" "));
    const defs = fragment.querySelector(":scope > defs");
    if (defs) {
        const byID = new Map(), keep = new Set();
        for (const child of defs.children) {
            for (const n of [child,...child.querySelectorAll("[id]")]) if (n.id) byID.set(n.id,child);
        }
        function scan(root) {
            for (const el of [root, ...root.querySelectorAll("*")]) {
                for (const attr of el.attributes) {
                    const matches = attr.value.matchAll(/#([^'")\s]+)/g);
                    for (const match of matches) {
                        const definition = byID.get(match[1]);
                        if (definition) keep.add(definition);
                    }
                }
            }
        }
        for (const child of fragment.children) if (child !== defs) scan(child);
        for (const definition of keep) scan(definition);
        for (const child of [...defs.children]) if (!keep.has(child)) child.remove();
        if (!defs.childElementCount) defs.remove();
    }
    return new XMLSerializer().serializeToString(fragment);
}

function stencilDialog(item, remove=false) {
    const dialog = $("stencilDialog"), name = $("stencilName");
    $("stencilTitle").textContent = remove ? "从图形库移除「" + item.name + "」？" : item ? "重命名图形" : "保存到我的图形";
    name.hidden = remove;
    name.required = !remove;
    name.value = item?.name || (selected.length === 1 ? caption(selected[0]) : "组合图形");
    $("commitStencil").textContent = remove ? "移除" : "保存";
    $("stencilForm").onsubmit = event => {
        event.preventDefault();
        if (!remove && !name.value.trim()) return;
        if (remove) post({kind:"removeStencil", id:item.id});
        else {
            const data = item ? {id:item.id} : {svg:stencilFragment()};
            post({kind:"saveStencil", name:name.value.trim(), ...data});
            $("stencilSearch").value = "";
            if ($("stencils").hidden) showStencils(true);
        }
        dialog.close();
    };
    dialog.showModal();
    if (!remove) name.select();
}

$("saveStencil").onclick = () => stencilDialog();
$("cancelStencil").onclick = () => $("stencilDialog").close();

function savedIcon(item) {
    const img = document.createElement("img");
    img.alt = "";
    img.draggable = false;
    img.src = "data:image/svg+xml;charset=utf-8," + encodeURIComponent(item.svg);
    return img;
}

let lastCatalog;
svgDesk.stencilLibrary = value => {
    if (value === lastCatalog) return;
    if (savedStencils.has(diagramGesture?.kind)) cancelDiagramGesture();
    const entries = JSON.parse(value);
    savedStencils.clear();
    $("myShapes")?.remove();
    const tiles = [];
    for (const item of entries) {
        const doc = new DOMParser().parseFromString(item.svg, "image/svg+xml");
        const box = doc.documentElement.viewBox?.baseVal;
        if (!box?.width || !box.height || doc.querySelector("parsererror")) continue;
        const kind = item.id;
        savedStencils.set(kind, {...item, doc, box});
        const tile = stencilTile(kind,item.name);
        tile.title = item.name + " · 拖动插入，右键管理";
        tile.oncontextmenu = event => {
            event.preventDefault();
            openMenu([
                entry("重命名…", () => stencilDialog(item)),
                entry("从图形库移除…", () => stencilDialog(item,true))
            ], event.clientX,event.clientY,tile);
        };
        tiles.push(tile);
    }
    if (tiles.length) {
        const group = stencilSection("我的图形", tiles);
        group.id = "myShapes";
        stencilList.prepend(group);
    }
    filterStencils();
    lastCatalog = value;
};

function savedSize(item) {
    const {width,height} = item.box;
    const scale = Math.min(1,baseBox.width*.65/width,baseBox.height*.65/height);
    return {width:width*scale,height:height*scale};
}

function addSavedStencil(item, center) {
    const nodes = [...item.doc.documentElement.children].map(n => model.importNode(n,true));
    duplicateIDs(nodes);
    const box = boxCenter(item.box);
    const scale = savedSize(item).width / item.box.width;
    selected = [];
    for (const n of nodes) {
        if (n.matches(tags)) {
            const transform = "translate(" + center.x + " " + center.y + ") scale(" + scale +
                ") translate(" + (-box.x) + " " + (-box.y) + ") ";
            n.setAttribute("transform",transform + (n.getAttribute("transform") || ""));
            selected.push(n);
        } else if (n.localName !== "defs") continue;
        model.documentElement.append(n);
    }
    tool = "select";
    surface.style.cursor = "default";
    editDone();
    revealDiagram(selected);
    surface.focus({preventScroll:true});
}
