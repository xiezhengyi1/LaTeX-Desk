// Route only difficult links on a rectilinear grid. Grid lines coincide with the
// padded edges of obstacles, so the route is independent of the current zoom.
function obstacleRoute(start, end, walls, gap) {
    const xs = [...new Set([start.x,end.x,...walls.flatMap(w=>[w.left,w.right])])].sort((a,b)=>a-b);
    const ys = [...new Set([start.y,end.y,...walls.flatMap(w=>[w.top,w.bottom])])].sort((a,b)=>a-b);
    const width = xs.length, size = width * ys.length;
    const index = p => ys.indexOf(p.y)*width + xs.indexOf(p.x);
    const source = index(start), destination = index(end);
    const right = new Uint8Array(size), down = new Uint8Array(size);
    for (const wall of walls) {
        const left = xs.indexOf(wall.left), last = xs.indexOf(wall.right);
        const top = ys.indexOf(wall.top), bottom = ys.indexOf(wall.bottom);
        for (let y = top; y <= bottom; y++) {
            const row = y*width;
            if (y > top && y < bottom) right.fill(1,row+left,row+last);
            if (y < bottom) down.fill(1,row+left+1,row+last);
        }
    }

    // Two arrival directions per point allow a bend penalty without losing a
    // slightly longer approach that later needs fewer turns.
    const cost = new Float64Array(size*2).fill(Infinity);
    const parent = new Int32Array(size*2).fill(-1);
    const queue = [];
    function offer(id, previous, distance) {
        if (cost[id] <= distance) return;
        cost[id] = distance;
        parent[id] = previous;
        const cell = id >> 1;
        const score = distance + Math.abs(xs[cell%width]-end.x) + Math.abs(ys[Math.floor(cell/width)]-end.y);
        let i = queue.length;
        while (i > 0) {
            const up = (i-1)>>1;
            if (queue[up].score <= score) break;
            queue[i] = queue[up];
            i = up;
        }
        queue[i] = {id, distance, score};
    }
    function pop() {
        const first = queue[0], last = queue.pop();
        if (!queue.length) return first;
        let i = 0;
        while (2*i+1 < queue.length) {
            let child = 2*i+1;
            if (child+1 < queue.length && queue[child+1].score < queue[child].score) child++;
            if (last.score <= queue[child].score) break;
            queue[i] = queue[child];
            i = child;
        }
        queue[i] = last;
        return first;
    }
    offer(2*source,-1,0);
    offer(2*source+1,-1,0);
    while (queue.length) {
        const {id,distance} = pop();
        if (distance !== cost[id]) continue;
        const cell = id>>1, x = cell%width, y = Math.floor(cell/width);
        if (cell === destination) {
            const result = [];
            for (let cursor=id;cursor!==-1;cursor=parent[cursor]) {
                const n = cursor>>1;
                const p = point(xs[n%width],ys[Math.floor(n/width)]);
                const a = result.at(-2);
                if (a && (a.x===p.x || a.y===p.y)) result.pop();
                result.push(p);
            }
            return result.reverse();
        }
        const horizontal = distance + (id%2 ? gap*1.5 : 0);
        const vertical = distance + (id%2 ? 0 : gap*1.5);
        if (x && !right[cell-1]) offer(2*(cell-1),id,horizontal + (xs[x]-xs[x-1]));
        if (x+1<width && !right[cell]) offer(2*(cell+1),id,horizontal + (xs[x+1]-xs[x]));
        if (y && !down[cell-width]) offer(2*(cell-width)+1,id,vertical + (ys[y]-ys[y-1]));
        if (y+1<ys.length && !down[cell]) offer(2*(cell+width)+1,id,vertical + (ys[y+1]-ys[y]));
    }
    return null;
}
