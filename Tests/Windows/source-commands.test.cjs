const test=require('node:test');
const assert=require('node:assert/strict');
const {commands,matchCommand,prefixEdits,breakLine,locationOf,diagnostics}=require('../../Windows/source-commands.mjs');

test('source bindings are unique and do not intercept IME or AltGr',()=>{
    assert.equal(new Set(commands.map(c=>c.key)).size,commands.length);
    for(const cmd of commands){
        const key=cmd.key.split('+').at(-1);
        assert.equal(matchCommand({key,ctrlKey:cmd.key.includes('Ctrl+'),altKey:cmd.key.includes('Alt+'),
                                   shiftKey:cmd.key.includes('Shift+')}),cmd.id);
    }
    assert.equal(matchCommand({key:'/',ctrlKey:true,isComposing:true}),undefined);
    assert.equal(matchCommand({key:'/',ctrlKey:true,getModifierState:()=>true}),undefined);
    assert.equal(matchCommand({key:'Tab'},true),'indent');
    assert.equal(matchCommand({key:'Tab'},false),undefined);
});
function apply(lines,cmd){
    return prefixEdits(lines,cmd).map(({pos,cut,add},i)=>lines[i].slice(0,pos)+add+lines[i].slice(pos+cut));
}
test('round trip mixed TeX comments and preserve whitespace and escaped percent',()=>{
    const lines=['  数据 😀','\t% 原有注释','', '  ','\\%'];
    const commented=apply(lines,'comment');
    assert.deepEqual(commented,['  % 数据 😀','\t% % 原有注释','','  ','% \\%']);
    assert.deepEqual(apply(commented,'comment'),lines);
    assert.deepEqual(apply(['%abc','  % %'], 'comment'),['abc','  %']);
    assert.deepEqual(apply([''],'comment'),['% ']);
    assert.deepEqual(apply(apply(lines,'indent'),'outdent'),lines);
});
test('newlines preserve indentation and continue non-empty items',()=>{
    assert.deepEqual(breakLine('  \\begin{figure}','\\end{figure}'),{insert:'    ',suffix:'\n  '});
    assert.equal(breakLine(' \\item 测试','').insert,' \\item ');
    assert.equal(breakLine(' \\item ','').insert,' ');
    assert.equal(breakLine(' \\item abc','suffix').insert,' ');
});
test('jump supports Chinese colon and checks document bounds',()=>{
    assert.deepEqual(locationOf(' 2：5 ',3),{line:1,ch:4});
    assert.deepEqual(locationOf('3',3),{line:2,ch:0});
    for(const value of ['4','0','2:0','1:-1','abc'])assert.equal(locationOf(value,3),undefined);
});
test('diagnostics do not confuse files sharing a name or repeat a line',()=>{
    const files=['a/main.tex','b/main.tex','test.sty'];
    const log='error: main.tex:2: ambiguous\nwarning: test.sty:1: earlier\nerror: C:\\paper\\b\\main.tex:9: wrong\nerror: ./b/main.tex:9: duplicate\nerror: a/main.tex:8: later';
    assert.deepEqual(diagnostics(log,files).map(x=>[x.name,x.line]),[['b/main.tex',8],['a/main.tex',7]]);
    assert.equal(diagnostics('warning: ./test.sty:1: hint',files)[0].message,'hint');
});
