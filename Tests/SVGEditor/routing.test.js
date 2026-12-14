// Run with node --test Tests/SVGEditor/routing.test.js
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const point = (x, y) => ({x, y});
const script = fs.readFileSync(path.join(__dirname, "../../Resources/SVGEditor/routing.js"), "utf8");
const route = vm.runInNewContext(script + "\nobstacleRoute", {point});

function verify(start, end, walls) {
    const points = route(start, end, walls, 1);
    assert.deepEqual(points[0], start);
    assert.deepEqual(points.at(-1), end);
    for (let i = 1; i < points.length; i++) {
        const a = points[i-1], b = points[i];
        assert.ok(a.x === b.x || a.y === b.y);
        assert.notDeepEqual(a, b);
        for (const r of walls) {
            assert.ok(Math.max(a.x,b.x) <= r.left || Math.min(a.x,b.x) >= r.right ||
                Math.max(a.y,b.y) <= r.top || Math.min(a.y,b.y) >= r.bottom);
        }
    }
    return points;
}

test("staggered walls take the inner zigzag in either direction", () => {
    const walls = [
        {left:15, right:25, top:-50, bottom:5},
        {left:40, right:50, top:-5, bottom:50},
        {left:70, right:80, top:-50, bottom:5}
    ];
    for (const x of [0,100]) {
        const points = verify(point(x,0), point(100-x,0), walls);
        assert.ok(points.every(p => Math.abs(p.y) <= 5));
    }
});

test("vertical connector avoids overlapping walls and merges collinear segments", () => {
    const points = verify(point(0,0), point(0,100), [
        {left:-10, right:8, top:10, bottom:55},
        {left:-2, right:22, top:45, bottom:90}
    ]);
    assert.equal(points.length, 4);
});

test("a blocked endpoint lets the caller use its fallback", () => {
    const walls = [{left:-5, right:5, top:-5, bottom:5}];
    assert.equal(route(point(0,0), point(30,30), walls, 1), null);
});

test("coincident ports need no extra bends", () => {
    assert.equal(verify(point(3,2), point(3,2), []).length, 1);
});
