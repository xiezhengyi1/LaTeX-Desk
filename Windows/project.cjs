const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const {pathToFileURL} = require('node:url');
const {randomUUID,createHash} = require('node:crypto');
const {spawn} = require('node:child_process');
const supported = /\.(tex|sty|cls|bib|bst|md|markdown|txt|svg|pdf)$/i;
const hash = bytes=>createHash('sha256').update(bytes).digest('hex');

class Project {
    constructor(folder) {
        this.root=fs.realpathSync(folder);
        this.id=randomUUID();
        this.versions=new Map();
    }
    file(name) {
        if (!supported.test(name) || /[:\\\0]/.test(name) || name.split('/').some(p=>!p || p==='..' || p==='.')) throw Error('文件路径无效');
        const file=path.join(this.root,name);
        const rel=path.relative(this.root,fs.realpathSync(file));
        if (rel.startsWith('..'+path.sep) || rel==='..' || path.isAbsolute(rel) || fs.lstatSync(file).isSymbolicLink()) throw Error('文件不在项目内');
        return file;
    }
    list() {
        const names=[];
        const visit=(dir,prefix)=>{
            for(const entry of fs.readdirSync(dir,{withFileTypes:true})) {
                if(entry.name.startsWith('.') || entry.name==='node_modules')continue;
                const name=prefix+entry.name;
                if(entry.isDirectory())visit(path.join(dir,entry.name),name+'/');
                else if(entry.isFile() && supported.test(name))names.push(name);
            }
        };
        visit(this.root,'');
        return names.sort((a,b)=>a.localeCompare(b,undefined,{numeric:true}));
    }
    read(name) {
        const bytes=fs.readFileSync(this.file(name));
        if (/\.pdf$/i.test(name))return new Uint8Array(bytes);
        const text=new TextDecoder('utf-8',{fatal:true}).decode(bytes);
        this.versions.set(name,{hash:hash(bytes),bom:bytes[0]===239 && bytes[1]===187 && bytes[2]===191});
        return text;
    }
    save(name,text) {
        const file=this.file(name);
        const version=this.versions.get(name);
        if (!version || typeof text!=='string' || /\.pdf$/i.test(name))throw Error('无法保存此文件');
        if (hash(fs.readFileSync(file))!==version.hash)throw Error(name+' 已在外部修改，未覆盖磁盘文件。请先备份当前编辑。');
        const bytes=Buffer.from((version.bom?'\uFEFF':'')+text);
        const temporary=file+'.'+randomUUID()+'.tmp';
        try {
            fs.writeFileSync(temporary,bytes,{flag:'wx',mode:fs.statSync(file).mode});
            fs.renameSync(temporary,file);
            version.hash=hash(bytes);
        } finally { fs.rmSync(temporary,{force:true}); }
    }
    target(name) {
        if (!/\.tex$/i.test(name))throw Error('请选择 TeX 主文件');
        const text=fs.readFileSync(this.file(name),'utf8');
        const root=text.match(/^\s*%\s*!\s*TeX\s+root\s*=\s*(.+?\.tex)\s*$/im)?.[1];
        if(root) return path.posix.join(path.posix.dirname(name),root.replaceAll('\\','/'));
        if (/^\s*\\documentclass\b/m.test(text))return name;
        return this.list().find(n=>/^main\.tex$/i.test(n)) || name;
    }
}
async function compile(project,name,engine,bundle,signal,onDownload) {
    const target=project.target(name);
    const file=project.file(target);
    const temp=fs.mkdtempSync(path.join(os.tmpdir(),'latex-desk-'));
    const args=['--untrusted','--color','never','--outdir',temp];
    // Tectonic checks for a URL first and treats a Windows drive letter as a scheme.
    if(bundle)args.push('--bundle',pathToFileURL(bundle).href);
    args.push(file);
    let log='';
    try {
        const status=await new Promise((resolve,reject)=>{
            const child=spawn(engine,args,{cwd:path.dirname(file),windowsHide:true});
            const stop=()=>child.kill();
            const timeout=setTimeout(stop,180000);
            signal.addEventListener('abort',stop,{once:true});
            for (const stream of [child.stdout,child.stderr])stream.setEncoding('utf8').on('data',data=>{
                log=(log+data).slice(-65536);
                const file=data.match(/note: downloading ([^\r\n]+)/)?.[1];
                if(file){timeout.refresh();onDownload?.(file);}
            });
            child.once('error',reject);
            child.once('close',code=>{
                clearTimeout(timeout);
                signal.removeEventListener('abort',stop);
                resolve(code);
            });
        });
        if(signal.aborted)throw Error('已停止编译');
        if(status!==0)throw Error(log || '编译超时或异常退出');
        const data=fs.readFileSync(path.join(temp,path.parse(file).name+'.pdf'));
        if (data.subarray(0,5).toString()!=='%PDF-')throw Error('编译未生成有效 PDF');
        return {target,hash:hash(data),data:new Uint8Array(data),log};
    } finally {fs.rmSync(temp,{recursive:true,force:true,maxRetries:3});}
}
module.exports={Project,compile,supported};
