const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const os=require('node:os');
const path=require('node:path');
const {createHash}=require('node:crypto');
const {TeXResources}=require('../../Windows/tex-resources.cjs');

const payload=Buffer.from('sample TeX archive');
const sum=createHash('sha256').update(payload).digest('hex')+'  texlive-v33.zip\n';
function fixture(t,request,pinned=true){
    const dir=fs.mkdtempSync(path.join(os.tmpdir(),'tex-store-'));
    t.after(()=>fs.rmSync(dir,{recursive:true,force:true}));
    const checksum=path.join(dir,'test.sha256');
    if(pinned)fs.writeFileSync(checksum,sum);
    return new TeXResources(path.join(dir,'TeX'),request,checksum);
}
test('download once, retain across launches and compile only from a complete archive',async t=>{
    let calls=0;
    const store=fixture(t,async url=>{
        assert.ok(url.endsWith('/texlive-v33.zip'));
        calls++;
        return new Response(payload);
    });
    const task=store.start();
    assert.equal(store.installed,undefined);
    assert.equal(store.start(),task);
    await task;
    assert.deepEqual(fs.readFileSync(store.installed),payload);
    const next=new TeXResources(store.directory);
    assert.equal(next.installed,store.file);
    await store.start();
    assert.equal(calls,1);
});
test('reject a corrupt download and allow retry with the published checksum',async t=>{
    let bad=true;
    const store=fixture(t,async url=>new Response(url.endsWith('SHA256SUMS.txt')?sum:bad?'truncated':payload),false);
    await store.start();
    assert.match(store.error,/校验失败/);
    assert.deepEqual(fs.readdirSync(store.directory),[]);
    bad=false;
    await store.start();
    assert.equal(store.error,'');
    assert.ok(store.installed);
});
test('cancel during transfer, discard partial file and keep on-demand mode',async t=>{
    const store=fixture(t,async()=>new Response(new ReadableStream({start(controller){controller.enqueue(payload);}})));
    const task=store.start();
    while(!store.received && store.task)await new Promise(resolve=>setTimeout(resolve,10));
    store.cancel();
    await task;
    assert.equal(store.status().busy,false);
    assert.equal(store.error,'');
    assert.deepEqual(fs.readdirSync(store.directory),[]);
});
