const stencilGroups = [
    ["基本形状", basicShapes],
    ["流程图", flowShapes],
    ["架构图标", Object.keys(symbols)]
];
const stencilList = $("stencilList");
const quickLinks = document.createElement("div");
quickLinks.id = "quickLinks";
quickLinks.hidden = true;
const dropPreview = document.createElement("div");
dropPreview.id = "dropPreview";
dropPreview.hidden = true;
$("sheet").append(quickLinks, dropPreview);

function stencilIcon(kind) {
    if (savedStencils.has(kind)) return savedIcon(savedStencils.get(kind));
    if (!Object.hasOwn(symbols, kind)) return outlineIcon(kind);
    const icon = document.createElementNS(ns, "svg");
    setAttrs(icon, {viewBox:"0 0 24 24", "aria-hidden":true});
    icon.append(shape("path", {d:symbols[kind], fill:"none", stroke:"currentColor",
        "stroke-width":1.6, "stroke-linecap":"round", "stroke-linejoin":"round"}));
    return icon;
}

function filterStencils() {
    const query = $("stencilSearch").value.trim().toLowerCase();
    for (const section of stencilList.children) {
        for (const tile of section.querySelectorAll("button")) {
            tile.hidden = !(section.firstChild.textContent + tile.textContent + tile.dataset.kind).toLowerCase().includes(query);
        }
        section.hidden = !section.querySelector("button:not([hidden])");
        if (query && !section.hidden) section.open = true;
    }
    $("stencilEmpty").hidden = !!stencilList.querySelector("details:not([hidden])");
}

function stencilTile(kind, name) {
    const tile = button("", event => {
        if (event.detail === 0) placeStencil(kind);
    }, name + " · 单击插入，或拖到画布和连线上");
    tile.dataset.kind = kind;
    const label = document.createElement("span");
    label.className = "tile-name";
    label.textContent = name;
    tile.append(stencilIcon(kind),label);
    tile.onpointerdown = event => startDiagramGesture(event, {kind});
    return tile;
}

function stencilSection(title, tiles) {
    const group = document.createElement("details");
    group.open = true;
    const heading = document.createElement("summary");
    heading.textContent = title;
    const grid = document.createElement("div");
    grid.className = "stencil-grid";
    grid.append(...tiles);
    group.append(heading, grid);
    return group;
}

function showStencils(show) {
    if (show && !model) return;
    if (show && !stencilList.childElementCount) {
        for (const [title, kinds] of stencilGroups) {
            const tiles = kinds.map(kind => stencilTile(kind, toolLabels[kind] || kind));
            stencilList.append(stencilSection(title, tiles));
        }
    }
    if (show) post({kind:"stencils"});
    $("stencils").hidden = !show;
    $("toggleStencils").setAttribute("aria-pressed", show);
    surface.focus({preventScroll:true});
}

$("toggleStencils").onclick = () => showStencils($("stencils").hidden);
$("closeStencils").onclick = () => showStencils(false);
$("stencilSearch").oninput = filterStencils;
$("layoutMenu").onclick = event => {
    if (!art) return;
    const owner = event.currentTarget, rect = owner.getBoundingClientRect();
    openMenu(layoutEntries(), rect.left, rect.bottom + 2, owner);
};

function stencilSize(kind) {
    if (savedStencils.has(kind)) return savedSize(savedStencils.get(kind));
    const unit = Math.min(baseBox.width, baseBox.height);
    if (Object.hasOwn(symbols, kind) || kind === "junction") {
        const side = unit * (kind === "junction" ? .055 : .085);
        return {width:side, height:side};
    }
    return {width:Math.min(baseBox.width * .18, unit * .25), height:unit * .115};
}

function stencilBox(kind, center) {
    const {width, height} = stencilSize(kind);
    return new DOMRect(center.x - width/2, center.y - height/2, width, height);
}

function placeStencil(kind) {
    if (!art) return;
    const center = boxCenter(camera);
    const size = stencilSize(kind);
    const m = art.getScreenCTM();
    const boxes = selectionUnits().filter(n => !isLine(n) && !n.matches(containerSelector)).map(bounds);
    function available(slot) {
        const p = slot.matrixTransform(m);
        return !boxes.some(r => Math.abs(r.x+r.width/2-p.x) < (r.width+size.width*m.a)/2 &&
                                Math.abs(r.y+r.height/2-p.y) < (r.height+size.height*m.d)/2);
    }
    if (available(center)) return addStencil(kind, center);
    const columns = Math.max(1, Math.min(24, Math.floor(camera.width / (size.width * 1.25))));
    const rows = Math.max(1, Math.min(24, Math.floor(camera.height / (size.height * 1.4))));
    for (let y = 0; y < rows; y++) {
        for (let x = 0; x < columns; x++) {
            const slot = point(camera.x + (x + .5) * camera.width / columns,
                               camera.y + (y + .5) * camera.height / rows);
            if (available(slot)) return addStencil(kind, slot);
        }
    }
    addStencil(kind, center);
}

function addStencil(kind, center, {from, edge} = {}) {
    if (!art || raw || suspended) return;
    if (savedStencils.has(kind)) return addSavedStencil(savedStencils.get(kind),center);
    const box = stencilBox(kind, center);
    const node = Object.hasOwn(symbols, kind) ? makeSymbol(kind, center, box.width) :
        createShape(kind, point(box.left,box.top), point(box.right,box.bottom));
    const m = art.getScreenCTM();
    const screenBox = rectBetween(point(box.left,box.top).matrixTransform(m), point(box.right,box.bottom).matrixTransform(m));
    const moved = edge ? spliceWire(edge, node, screenBox) : [];
    model.documentElement.append(node);
    if (from) connectNodes(from, node);
    selected = [node];
    tool = "select";
    surface.style.cursor = "default";
    editDone();
    revealDiagram([node, ...moved]);
    surface.focus({preventScroll:true});
}

const directions = {
    e:{name:"右", dx:1, dy:0, angle:0},
    s:{name:"下", dx:0, dy:1, angle:90},
    w:{name:"左", dx:-1, dy:0, angle:180},
    n:{name:"上", dx:0, dy:-1, angle:270}
};

function positionQuickLinks(rect) {
    const node = selected.length === 1 && selected[0];
    quickLinks.hidden = !rect || !node || !canSnapTo(node) || tool !== "select" || painting ||
        node.matches(textBoxSelector) || !!drag?.moved || !!labelEdit;
    if (quickLinks.hidden) return;
    const center = boxCenter(rect);
    for (const button of quickLinks.children) {
        const {dx, dy} = directions[button.dataset.direction];
        button.style.left = center.x + dx * (rect.width/2 + 20) + "px";
        button.style.top = center.y + dy * (rect.height/2 + (dy === -1 ? 37 : 20)) + "px";
    }
}

function extendDiagram(from, side, kind) {
    const {dx, dy} = directions[side];
    const box = bounds(from), center = boxCenter(box);
    const size = stencilSize(kind), scale = art.getScreenCTM();
    const width = size.width * scale.a, height = size.height * scale.d;
    const gap = diagramGap();
    center.x += dx * ((box.width + width)/2 + gap);
    center.y += dy * ((box.height + height)/2 + gap);
    // Skip occupied slots, ignoring container backgrounds that enclose the source.
    const obstacles = selectionUnits().filter(n => n !== from && !isLine(n)).map(bounds)
        .filter(r => !(r.left <= box.left && r.top <= box.top && r.right >= box.right && r.bottom >= box.bottom));
    const first = point(center.x, center.y);
    for (let i = 0; i < 2 * obstacles.length; i++) {
        if (!obstacles.some(r => Math.abs(r.x+r.width/2-center.x) < (r.width+width)/2 + gap/3 &&
                                 Math.abs(r.y+r.height/2-center.y) < (r.height+height)/2 + gap/3)) break;
        const slot = Math.ceil((i+1)/2) * (i % 2 ? -1 : 1);
        center.x = first.x + Math.abs(dy) * slot * (width + gap);
        center.y = first.y + Math.abs(dx) * slot * (height + gap);
    }
    addStencil(kind, inRoot(center), {from});
}

function quickMenu(owner) {
    const from = selected[0], side = owner.dataset.direction;
    if (!from || !canSnapTo(from)) return;
    const add = kind => extendDiagram(from, side, kind);
    const rect = owner.getBoundingClientRect();
    openMenu([
        entry("复制并连线", () => { cloneConnected(side); revealDiagram(selected); }),
        null, ...shapeChoices(["rect","roundrect","diamond","terminal","data","database"], add),
        branch("更多形状", shapeChoices([...basicShapes,...flowShapes], add))
    ], rect.right + 3, rect.top, owner);
}

for (const [side, direction] of Object.entries(directions)) {
    const title = "向" + direction.name + "添加并连接，或拖到已有图形";
    const control = button("", event => {
        if (event.detail === 0) quickMenu(control);
    }, title);
    control.dataset.direction = side;
    control.setAttribute("aria-label", title);
    control.setAttribute("aria-haspopup", "menu");
    const arrow = document.createElementNS(ns, "svg");
    setAttrs(arrow, {viewBox:"0 0 16 16", "aria-hidden":true});
    const path = document.createElementNS(ns,"path");
    setAttrs(path, {d:"M2 8H14M9 3L14 8L9 13", fill:"none", stroke:"currentColor",
        "stroke-width":2, "stroke-linecap":"round", "stroke-linejoin":"round"});
    arrow.append(path);
    arrow.style.transform = "rotate(" + direction.angle + "deg)";
    control.append(arrow);
    control.onpointerdown = event => startDiagramGesture(event, {from:selected[0], side});
    quickLinks.append(control);
}

let diagramGesture = null;
function startDiagramGesture(event, action) {
    if (event.button !== 0 || !art || drag || diagramGesture) return;
    event.preventDefault();
    finishText(true);
    const owner = event.currentTarget;
    if (event.isTrusted) owner.setPointerCapture(event.pointerId);
    diagramGesture = {...action, owner, id:event.pointerId, start:screenPoint(event)};
}

function cancelDiagramGesture() {
    if (!diagramGesture) return;
    const {owner, id} = diagramGesture;
    diagramGesture = null;
    if (owner.hasPointerCapture(id)) owner.releasePointerCapture(id);
    dropPreview.hidden = true;
    $("wire").setAttribute("hidden", "");
    showSite(null);
    hideDragFeedback();
}

function updateDiagramGesture(event) {
    const gesture = diagramGesture;
    if (!gesture || event.pointerId !== gesture.id) return;
    const p = screenPoint(event);
    if (!gesture.moved && Math.hypot(p.x-gesture.start.x,p.y-gesture.start.y) < 4) return;
    gesture.moved = true;
    gesture.inside = p.x >= 0 && p.x <= frame.clientWidth && p.y >= 0 && p.y <= frame.clientHeight;
    if (gesture.from) {
        const start = portPoints(gesture.from).find(site => site.side === gesture.side);
        const target = gesture.inside && hitStack(p).find(n => canSnapTo(n) && !n.contains(gesture.from) && !gesture.from.contains(n));
        gesture.target = target;
        const site = target ? portPoints(target).sort((a,b) =>
            Math.hypot(a.p.x-start.p.x,a.p.y-start.p.y) - Math.hypot(b.p.x-start.p.x,b.p.y-start.p.y))[0] : null;
        showSite(site);
        guideLine(start.p, site?.p || p, "elbow");
        return;
    }
    dropPreview.hidden = !gesture.inside;
    if (!gesture.inside) { hideDragFeedback(); return; }
    const m = art.getScreenCTM(), size = stencilSize(gesture.kind);
    const width = size.width * m.a, height = size.height * m.d;
    const box = new DOMRect(p.x-width/2,p.y-height/2,width,height);
    gesture.edge = null;
    if (snapping && !event.metaKey) {
        gesture.edges ??= diagramGraph().edges.filter(({wire}) =>
            wire.parentNode === model.documentElement && !wire.hasAttribute("data-desk-bend") &&
            (wire.localName === "line" || isElbow(wire) || wire.getAttribute("data-desk-connector") === "curve"));
        if (!savedStencils.has(gesture.kind)) {
            gesture.edge = gesture.edges.find(({wire}) => nearLineStroke(preview.get(wire),p,7));
        }
        gesture.targets ??= snapTargets([]);
        box.x += snapDelta("x",0,box,gesture.targets.x);
        box.y += snapDelta("y",0,box,gesture.targets.y);
    } else hideDragFeedback();
    gesture.center = inRoot(boxCenter(box));
    indicateContainer(box, []);
    if (!gesture.icon) {
        gesture.icon = stencilIcon(gesture.kind);
        dropPreview.replaceChildren(gesture.icon);
    }
    dropPreview.classList.toggle("insert", !!gesture.edge);
    rectStyle(dropPreview, box);
}

function finishDiagramGesture(event) {
    const gesture = diagramGesture;
    if (!gesture || event.pointerId !== gesture.id) return;
    updateDiagramGesture(event);
    cancelDiagramGesture();
    if (!gesture.moved) {
        if (gesture.from) quickMenu(gesture.owner);
        else placeStencil(gesture.kind);
    } else if (gesture.inside) {
        if (gesture.target) {
            selected = [connectNodes(gesture.from, gesture.target)];
            editDone();
            surface.focus({preventScroll:true});
        } else if (gesture.kind) addStencil(gesture.kind, gesture.center, {edge:gesture.edge});
    }
}

document.addEventListener("pointermove", updateDiagramGesture);
document.addEventListener("pointerup", finishDiagramGesture);
for (const type of ["pointercancel", "lostpointercapture"]) {
    document.addEventListener(type, event => {
        if (event.pointerId === diagramGesture?.id) cancelDiagramGesture();
    });
}
window.addEventListener("blur", cancelDiagramGesture);
document.addEventListener("keydown", event => {
    if (!diagramGesture) return;
    if (event.key === "Escape") cancelDiagramGesture();
    event.stopPropagation();
    event.preventDefault();
}, true);
post({kind:"ready"});
