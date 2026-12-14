// Run with node --test Tests/SVGEditor/*.test.js
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const script = fs.readFileSync(path.join(__dirname,"../../Resources/SVGEditor/arrows.js"),"utf8");
const {headInset,shaftPattern} = vm.runInNewContext(script + "\n({headInset,shaftPattern})", {
    round: n=>Number(n.toFixed(5))
});

test("a thick shaft ends within the triangular arrow, not at the tip",()=>{
    for (const width of [1,3,8,12]) {
        const size=18;
        const cut=headInset("triangle",size,width);
        assert.ok(cut<=.9*size && cut*8/9>=width);
    }
    assert.equal(headInset("none",18,8),0);
    assert.equal(headInset("custom",18,8),0);
});

test("independently sized ends preserve a solid run between them",()=>{
    const start=headInset("triangle",18,9);
    const end=headInset("triangle",44,9);
    const result=shaftPattern(300,start,end,"none",0);
    const [length,gap]=result.array.split(" ").map(Number);
    assert.equal(-result.offset,start);
    assert.ok(Math.abs(start+length+end-300)<1e-8);
    assert.ok(gap>300);
});

test("trimmed dashes keep their phase and cannot repeat past the tip",()=>{
    const result=shaftPattern(100,12,17,"6px, 4px",0);
    assert.equal(result.offset,-12);
    const runs=result.array.split(" ").map(Number);
    assert.equal(runs[0],4);
    assert.equal(runs.at(-2),3);
    assert.ok(runs.pop()>100);
    assert.equal(runs.reduce((a,b)=>a+b,0),71);
});

test("very short connectors leave the shaft hidden between overlapping heads",()=>{
    const result=shaftPattern(5,8,4,"none",0);
    assert.ok(-result.offset>5);
    assert.ok(+result.array.split(" ")[1]>-result.offset);
});

test("unsupported or exceptionally dense imported patterns remain untouched",()=>{
    assert.equal(shaftPattern(500,2,4,"3% 5%",0),null);
    assert.equal(shaftPattern(1e8,10,20,"2px 3px",0),null);
});
