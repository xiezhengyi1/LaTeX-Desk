const containerSelector = "g[data-desk-container]";
const containerHint = document.createElement("div");
containerHint.id = "containerHint";
containerHint.hidden = true;
$("sheet").append(containerHint);

function makeContainer(box, title, orientation, pool) {
    const {x,y,width,height} = box;
    const unit = Math.min(baseBox.width,baseBox.height);
    const horizontal = orientation === "row";
    const head = horizontal ? Math.min(width*.3,unit*.17) : Math.min(height*.25,unit*.065);
    const frame = shape("g", {"data-desk-container":orientation,"data-desk-group":"1"});
    if (pool) frame.setAttribute("data-desk-pool",pool);
    const style = {stroke:"#8593a4","stroke-width":round(unit/640)};
    frame.append(shape("rect",{x,y,width,height,fill:"none","pointer-events":"stroke",...style}));
    frame.append(shape("rect",{x,y,width:horizontal?head:width,height:horizontal?height:head,fill:"#edf2f8",...style}));
    const text = shape("text", {
        x:x+(horizontal?head:width)/2, y:y+(horizontal?height:head)/2,
        "text-anchor":"middle","dominant-baseline":"central","font-size":unit*.027,
        "font-family":"Helvetica, sans-serif","font-weight":600,fill:"#24374b"
    });
    text.textContent = title;
    frame.append(text);
    return frame;
}

function insertContainers(orientation, wrap=false) {
    const root = model.documentElement;
    const unit = Math.min(baseBox.width,baseBox.height);
    const single = orientation === "box";
    const pool = single ? null : uid();
    const count = single ? 1 : 3;
    let area;
    if (wrap) {
        const r = selectionBox(), pad = unit*.04, head = unit*.065;
        area = new DOMRect(r.x-pad,r.y-pad-head,r.width+2*pad,r.height+2*pad+head);
    } else {
        const c = insertionPoint || boxCenter(camera);
        const w = baseBox.width * (single ? .45 : .86), h = baseBox.height * (single ? .38 : .8);
        area = new DOMRect(c.x-w/2,c.y-h/2,w,h);
    }
    const frames = [];
    const width = orientation === "column" ? area.width/count : area.width;
    const height = orientation === "row" ? area.height/count : area.height;
    for (let i=0;i<count;i++) {
        const left = area.x+(orientation === "column" ? i*width : 0);
        const top = area.y+(orientation === "row" ? i*height : 0);
        const box = new DOMRect(left,top,width,height);
        frames.push(makeContainer(box,single?"容器":"泳道 "+(i+1),orientation,pool));
    }
    const first = [...root.children].find(n=>n.matches(tags));
    if (first) first.before(...frames);
    else root.append(...frames);
    selected = frames;
    tool = "select";
    surface.style.cursor = "default";
    editDone();
    revealDiagram(frames);
}

function laneSet(frame) {
    const id = frame.getAttribute("data-desk-pool");
    return [...frame.parentElement.children].filter(n => id && n.getAttribute("data-desk-pool") === id);
}

function appendLane(frame) {
    const lanes = laneSet(frame);
    const row = frame.getAttribute("data-desk-container")==="row";
    const last = lanes.reduce((best,n) => {
        const axis = row ? "bottom" : "right";
        return bounds(n)[axis] > bounds(best)[axis] ? n : best;
    });
    const clone = last.cloneNode(true);
    duplicateIDs([clone]);
    clone.setAttribute("data-desk-pool",frame.getAttribute("data-desk-pool"));
    const label = clone.querySelector("text");
    if (label) label.textContent = "泳道 " + (lanes.length+1);
    last.after(clone);
    selected = [clone];
    paint(false);
    const r = bounds(last);
    transform(transformState(clone),translate(row?0:r.width,row?r.height:0),true);
    updateConnections(true);
    commit();
    revealDiagram(selected);
}

// Membership is geometric. A node remains individually editable and can leave a lane
// without a reparent operation that changes inherited styles or coordinate systems.
function containerMoveNodes(nodes) {
    const members = new Set(nodes);
    for (const frame of nodes) {
        if (!frame.matches(containerSelector)) continue;
        for (const member of enclosedObjects(frame)) members.add(member);
    }
    return outermost([...members]);
}

function indicateContainer(rect, moving) {
    containerHint.hidden = true;
    if (!art || !rect || moving.some(n => n.matches(containerSelector))) return;
    for (const n of model.querySelectorAll(containerSelector)) {
        if (locked(n) || !visibleOnCanvas(n)) continue;
        const r = bounds(n);
        if (rect.left >= r.left && rect.right <= r.right && rect.top >= r.top && rect.bottom <= r.bottom) {
            rectStyle(containerHint,r);
            containerHint.hidden = false;
            return;
        }
    }
}

function containerEntries(frame) {
    if (!frame?.matches(containerSelector)) return [entry("用容器包围选区",()=>insertContainers("box",true))];
    const actions = [entry("编辑标题",()=>beginLabel(frame))];
    if (frame.hasAttribute("data-desk-pool")) {
        actions.push(entry("追加泳道",()=>appendLane(frame)),entry("选择整组泳道",()=>choose(laneSet(frame))));
    }
    actions.push(entry("仅移除外框",()=>runAction("remove")));
    return actions;
}
