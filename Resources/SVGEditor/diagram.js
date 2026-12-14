// Work in screen coordinates so groups with different ancestor transforms share a layout.
function diagramGraph() {
    const {attached} = connectionIndex ??= indexConnections();
    const display = new Map(), edges = [];
    const vertices = new Map();
    function vertex(node) {
        if (!vertices.has(node)) vertices.set(node, {node, rect:bounds(node), incoming:new Set(), outgoing:new Set()});
        return vertices.get(node);
    }
    for (const [wire, sites] of attached) {
        if (locked(wire) || !visibleOnCanvas(wire, display)) continue;
        const [from, to] = sites.map(site => site.target && selectionUnit(site.target));
        if (from === to || !canSnapTo(from) || !canSnapTo(to) || from.contains(to) || to.contains(from)) continue;
        if (!visibleOnCanvas(from, display) || !visibleOnCanvas(to, display)) continue;
        const a = vertex(from), b = vertex(to);
        a.outgoing.add(b);
        b.incoming.add(a);
        edges.push({wire, a, b});
    }
    return {vertices, edges};
}

function layoutEntries() {
    const graph = diagramGraph();
    const chosen = new Set(arrangementObjects().filter(canSnapTo));
    let items = [...graph.vertices.values()];
    let scope = "全部连通图形";
    if (!chosen.size && selected.length) {
        const wires = new Set(selected.filter(isLine));
        const edge = graph.edges.find(candidate => wires.has(candidate.wire));
        if (edge) chosen.add(edge.a.node);
        else items = [];
    }
    if (chosen.size === 1) {
        const start = graph.vertices.get(selectionUnit([...chosen][0]));
        const component = new Set(start ? [start] : []);
        for (const item of component) {
            for (const neighbor of [...item.incoming, ...item.outgoing]) component.add(neighbor);
        }
        items = [...component];
        scope = "当前连通图形";
    } else if (chosen.size > 1) {
        items = items.filter(item => chosen.has(item.node));
        scope = "选中的连通图形";
    }
    const included = new Set(items);
    const links = graph.edges.filter(edge => included.has(edge.a) && included.has(edge.b));
    const linked = new Set(links.flatMap(edge => [edge.a, edge.b]));
    const grid = [...chosen].filter(node => visibleOnCanvas(node)).map(node => ({node, rect:bounds(node)}));
    return [
        entry(links.length ? scope : "请用连接线连接图形", null, "", true),
        entry("从左到右", () => layoutFlow(linked, true), "→", !links.length),
        entry("从上到下", () => layoutFlow(linked, false), "↓", !links.length),
        null, entry("选区排成网格", () => layoutGrid(grid), "", grid.length < 2)
    ];
}

function layoutFlow(items, horizontal) {
    const along = horizontal ? "width" : "height";
    const across = horizontal ? "height" : "width";
    const secondary = horizontal ? "y" : "x";
    const pending = new Set(items), ready = [], levels = [];
    for (const item of items) {
        item.depth = 0;
        item.parents = [...item.incoming].filter(parent => items.has(parent)).length;
        if (!item.parents) ready.push(item);
    }
    // Break a feedback loop at the vertex with the fewest unresolved dependencies.
    for (let i = 0; pending.size; i++) {
        if (i === ready.length) {
            let first;
            for (const candidate of pending) {
                if (!first || candidate.parents < first.parents) first = candidate;
            }
            ready.push(first);
        }
        const node = ready[i];
        pending.delete(node);
        (levels[node.depth] ??= []).push(node);
        for (const child of node.outgoing) {
            if (!pending.has(child)) continue;
            child.depth = Math.max(child.depth, node.depth + 1);
            if (--child.parents === 0) ready.push(child);
        }
    }
    const all = union([...items].map(item => item.rect));
    const gap = diagramGap();
    const spans = levels.map(level => level.reduce((sum, item) => sum + item.rect[across], 0) + gap * (level.length - 1));
    const maxSpan = Math.max(...spans);
    let pos = horizontal ? all.x : all.y;
    const changes = [];
    for (const [i, level] of levels.entries()) {
        level.sort((a,b) => a.rect[secondary] - b.rect[secondary]);
        const thickness = Math.max(...level.map(item => item.rect[along]));
        let offset = all[secondary] + (maxSpan - spans[i]) / 2;
        for (const item of level) {
            const primary = pos + (thickness - item.rect[along]) / 2;
            changes.push(horizontal ? placeItem(item, primary, offset) : placeItem(item, offset, primary));
            offset += item.rect[across] + gap;
        }
        pos += thickness + gap * 1.5;
    }
    applyArrangement(changes);
    revealDiagram([...items].map(item => item.node));
}

function layoutGrid(items) {
    const gap = diagramGap();
    const box = union(items.map(item => item.rect));
    const columns = Math.ceil(Math.sqrt(items.length));
    const width = Math.max(...items.map(item => item.rect.width));
    const height = Math.max(...items.map(item => item.rect.height));
    items.sort((a,b) => a.rect.y - b.rect.y);
    const changes = [];
    for (let i = 0; i < items.length; i += columns) {
        const row = items.slice(i, i + columns).sort((a,b) => a.rect.x - b.rect.x);
        for (const [j, item] of row.entries()) {
            changes.push(placeItem(item,
                box.x + j * (width + gap) + (width - item.rect.width) / 2,
                box.y + i / columns * (height + gap) + (height - item.rect.height) / 2));
        }
    }
    applyArrangement(changes);
    revealDiagram(items.map(item => item.node));
}

function diagramGap() {
    return Math.min(baseBox.width, baseBox.height) * .07 * Math.abs(art.getScreenCTM().a);
}

function placeItem({node, rect}, x, y) {
    return {state:transformState(node), matrix:translate(x - rect.x, y - rect.y)};
}

function revealDiagram(nodes) {
    const area = union(nodes.map(bounds));
    const page = paperBounds();
    if (area.left < page.left || area.right > page.right || area.top < page.top || area.bottom > page.bottom) {
        $("growCanvas").hidden = false;
    }
    if (area.left >= 0 && area.top >= 0 && area.right <= surface.clientWidth && area.bottom <= surface.clientHeight) return;
    const top = inRoot(point(area.left, area.top)), bottom = inRoot(point(area.right, area.bottom));
    const region = union([camera, rectBetween(top, bottom)]);
    const margin = Math.min(baseBox.width, baseBox.height) * .04;
    camera = new DOMRect(region.x - margin, region.y - margin, region.width + 2 * margin, region.height + 2 * margin);
    viewCamera();
}

$("growCanvas").onclick = () => {
    if (!art) return;
    const visible = new Map();
    const content = objects().filter(n => n.localName !== "g" && visibleOnCanvas(n, visible));
    if (!content.length) return;
    const box = union(content.map(bounds));
    const a = inRoot(point(box.left, box.top)), b = inRoot(point(box.right, box.bottom));
    const pad = Math.min(baseBox.width, baseBox.height) * .04;
    const expanded = union([baseBox, new DOMRect(a.x-pad, a.y-pad, b.x-a.x+2*pad, b.y-a.y+2*pad)]);
    applyViewBox([expanded.x,expanded.y,expanded.width,expanded.height].map(round), false);
    $("growCanvas").hidden = true;
};

function connectNodes(from, to) {
    const origin = point(0, 0);
    const wire = createShape("elbow", origin, origin);
    bindSite(wire, "start", {n:from, floating:true});
    bindSite(wire, "end", {n:to, floating:true});
    model.documentElement.append(wire);
    return wire;
}

// Insert a node on a bound wire. Keep its original label on the first segment.
// Reserve space downstream on short horizontal/vertical links before rebinding them.
function spliceWire(edge, node, box) {
    const {wire, a, b} = edge;
    const start = boxCenter(a.rect), end = boxCenter(b.rect);
    const dx = end.x - start.x, dy = end.y - start.y;
    const horizontal = Math.abs(dx) >= Math.abs(dy);
    const axis = horizontal ? "x" : "y", size = horizontal ? "width" : "height";
    const sign = Math.sign(end[axis] - start[axis]) || 1;
    const gap = diagramGap() * .7;
    const before = (a.rect[size] + box[size]) / 2 + gap;
    const after = (b.rect[size] + box[size]) / 2 + gap;
    const distance = Math.abs(end[axis] - start[axis]);
    const advance = Math.max(0, before + after - distance);
    const moved = new Set();
    if (Math.abs(horizontal ? dy : dx) < box[horizontal ? "height" : "width"] / 2) {
        const center = boxCenter(box);
        const offset = Math.max(before, Math.min(distance - after, (center[axis] - start[axis]) * sign));
        const shift = start[axis] + offset * sign - center[axis];
        if (advance > 0) {
            moved.add(b);
            for (const item of moved) {
                for (const next of item.outgoing) if (next !== a) moved.add(next);
            }
            for (const item of moved) {
                const state = transformState(item.node);
                if (state) transform(state, translate(horizontal ? advance * sign : 0, horizontal ? 0 : advance * sign), true);
            }
        }
        node.setAttribute("transform", "translate(" + [horizontal ? shift / art.getScreenCTM().a : 0,
            horizontal ? 0 : shift / art.getScreenCTM().d].map(round).join(" ") + ") " + (node.getAttribute("transform") || ""));
    }
    const second = wire.cloneNode(true);
    second.id = uid();
    if (second.hasAttribute(wireMaskKey)) clearWireLabelMask(second);
    bindSite(wire, "end", {n:node, floating:true});
    bindSite(second, "start", {n:node, floating:true});
    wire.after(second);
    return [...moved].map(item => item.node);
}
