const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const os=require('node:os');
const path=require('node:path');
const {Project}=require('../../Windows/project.cjs');
function fixture(t) {
    const root=fs.mkdtempSync(path.join(os.tmpdir(),'desk-tests-'));
    t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
    fs.mkdirSync(path.join(root,'章节'));
    fs.writeFileSync(path.join(root,'main.tex'),'\\documentclass{article}');
    fs.writeFileSync(path.join(root,'章节','a.tex'),'% !TeX root = ../main.tex');
    return new Project(root);
}
test('handles Unicode paths and TeX root directives',t=>{
    const p=fixture(t);
    assert.equal(p.target('章节/a.tex'),'main.tex');
    assert.equal(p.target('main.tex'),'main.tex');
    assert.ok(p.list().includes('章节/a.tex'));
});
test('blocks path traversal and writing an unopened file',t=>{
    const p=fixture(t);
    for(const name of ['../test.tex','/test.tex','C:/test.tex','dir/../main.tex','file.exe'])assert.throws(()=>p.file(name));
    assert.throws(()=>p.save('main.tex','unexpected'));
});
test('preserves BOM and refuses stale writes',t=>{
    const p=fixture(t);
    const file=p.file('main.tex');
    fs.writeFileSync(file,'\uFEFFfirst');
    assert.equal(p.read('main.tex'),'first');
    p.save('main.tex','second');
    assert.equal(fs.readFileSync(file,'utf8'),'\uFEFFsecond');
    fs.writeFileSync(file,'external');
    assert.throws(()=>p.save('main.tex','third'));
    assert.equal(fs.readFileSync(file,'utf8'),'external');
});
