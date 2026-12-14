import * as pdf from './pdf.js';
const $=id=>document.getElementById(id);
const api=window.desk, main=document.querySelector('main'),docs=new Map();
let selection=0,project,active,frame,revision=0,building=0,compileID=0,tex,previewTarget,details='',errorLine,outlineTimer;
let dark=localStorage.theme?localStorage.theme==='dark':matchMedia('(prefers-color-scheme:dark)').matches;
const cm=CodeMirror($('source'),{lineNumbers:true,lineWrapping:true,tabSize:2,indentUnit:2,indentWithTabs:false});
const ext=name=>name.split('.').at(-1).toLowerCase();
const base=name=>name.split('/').at(-1);
function status(text,more=''){
    $('message').textContent=text;
    $('message').title=more?'点击查看详情':text;
    details=more;
}
function failure(error) {
    const message=String(error.message||error).replace(/^Error invoking remote method .*?Error: /,'');
    status(message.split('\n').find(t=>t.includes('error:'))||message.split('\n')[0],message);
    console.error(message);
}
const guarded=fn=>(...args)=>Promise.resolve().then(()=>fn(...args)).catch(failure);
window.addEventListener('unhandledrejection',event=>failure(event.reason));
function button(label,title,action){
    const b=document.createElement('button');b.textContent=label;b.title=title;b.onclick=guarded(action);return b;
}
function updateTheme(){
    document.documentElement.classList.toggle('dark',dark);
    const w=frame?.contentWindow;
    w?.svgDesk?.appearance(1,14,dark);
    if(w?.updateMarkdown)w.updateMarkdown(active.text,dark,1,revision);
}
updateTheme();
let resourceTimer;
async function updateResources(action='status'){
    clearTimeout(resourceTimer);
    const state=await api.resources(action);
    const button=$('resourceAction'),progress=$('resourceProgress');
    const description=$('resourceStatus');
    progress.hidden=!state.busy;
    $('resourceError').hidden=!state.error;
    $('resourceError').textContent=state.error;
    if(state.busy){
        description.textContent='正在下载并校验离线资源 · '+Math.floor(state.received/1e6)+' MB'+
            (state.total?' / '+Math.ceil(state.total/1e6)+' MB':'');
        if(state.total){progress.max=state.total;progress.value=state.received;}
        else progress.removeAttribute('value');
        if($('preferences').open)resourceTimer=setTimeout(guarded(()=>updateResources()),500);
    }else{
        description.textContent=state.installed?'完整离线资源已就绪 · v33':
            '编译时按需下载并缓存。首次编译需要联网，已缓存的资源可离线使用。';
    }
    button.textContent=state.busy?'取消下载':state.installed?'移除离线包…':'下载完整离线资源包（约 1.5 GB）';
    button.disabled=false;
    button.onclick=guarded(async()=>{
        button.disabled=true;
        try{await updateResources(state.busy?'cancel':state.installed?'remove':'download');}
        finally{button.disabled=false;}
    });
}
$('settings').onclick=guarded(async()=>{
    $('preferences').showModal();
    await updateResources();
});
$('preferences').onclose=()=>clearTimeout(resourceTimer);
api.onDownload(file=>{if(building)status('正在下载编译资源 · '+file);});
$('theme').onclick=()=>{dark=!dark;localStorage.theme=dark?'dark':'light';updateTheme();};
function tree(){
    const nav=$('files'),folders=new Map([['',nav]]);
    const collapsed=new Set(Array.from(nav.querySelectorAll('details:not([open])'),n=>n.dataset.path));
    nav.replaceChildren();
    const query=$('filter').value.toLowerCase();
    for(const file of project.files){
        if(!file.toLowerCase().includes(query))continue;
        let parent=nav,prefix='';
        for(const part of file.split('/').slice(0,-1)){
            prefix+=part+'/';
            if(!folders.has(prefix)){
                const folder=document.createElement('details'),summary=document.createElement('summary');
                folder.dataset.path=prefix;folder.open=!!query||!collapsed.has(prefix);
                summary.textContent=part;folder.append(summary);parent.append(folder);folders.set(prefix,folder);
            }
            parent=folders.get(prefix);
        }
        const icon=({tex:'Σ',md:'#',markdown:'#',svg:'◇',pdf:'▤',bib:'❞'})[ext(file)]||'·';
        const b=button(icon+'　'+base(file),file,()=>select(file));
        b.dataset.file=file;b.classList.toggle('active',file===active?.name);parent.append(b);
    }
}
function tabs(){
    $('tabs').replaceChildren();
    for(const d of docs.values()){
        const b=button(base(d.name)+(d.dirty?' •':''),d.name,()=>select(d.name));
        b.classList.toggle('active',d===active);
        const close=document.createElement('span');close.textContent='×';close.title='关闭';
        close.onclick=e=>{e.stopPropagation();closeTab(d);};b.append(close);$('tabs').append(b);
        if(active===d)b.scrollIntoView({block:'nearest',inline:'nearest'});
    }
    api.dirty([...docs.values()].some(d=>d.dirty));
}
function closeTab(d){
    flush();
    if(d.dirty && !confirm('放弃 '+base(d.name)+' 未保存的修改？'))return;
    docs.delete(d.name);
    if(d===active){
        clearEditor();
        const prev=[...docs.keys()].at(-1);
        if(prev)select(prev);else {cm.swapDoc(new CodeMirror.Doc(''));cm.setOption('readOnly',true);$('path').textContent='请选择文件';$('tools').replaceChildren();$('outline').replaceChildren();tree();}
    }
    tabs();
}
function outline(){
    $('outline').replaceChildren();
    const markdown=active?.md;
    for(const [line,text] of (active?.text||'').split(/\r?\n/).entries()){
        const m=markdown?text.match(/^(#{1,6})\s+(.+)/):text.match(/^\s*\\((?:sub)*section|chapter)\*?\s*\{(.+?)\}/);
        if(!m)continue;
        const b=button(m[2],m[2],()=>{
            if(markdown && active.mode!=='source')frame?.contentWindow.revealMarkdownHeading(line+1);
            if(!$('source').hidden)jump(line);
        });
        b.style.paddingLeft=(6+12*(markdown?m[1].length-1:m[1].split('sub').length-1))+'px';
        $('outline').append(b);
    }
}
function jump(line){cm.focus();cm.setCursor(line,0);cm.scrollIntoView({line,ch:0},120);}
function modified(d,text){
    if(!d||d.text===text)return;
    d.text=text;
    if(!d.dirty){d.dirty=true;tabs();}
    clearTimeout(outlineTimer);outlineTimer=setTimeout(outline,250);
}
cm.on('change',()=>{
    if(!active || active.doc!==cm.getDoc())return;
    const value=cm.getValue();
    modified(active,value);
    if(active.mode==='split' && frame?.contentWindow?.updateMarkdown)frame.contentWindow.updateMarkdown(value,dark,1,++revision);
});
cm.on('cursorActivity',()=>{const loc=cm.getCursor();$('position').textContent='行 '+(loc.line+1)+'　列 '+(loc.ch+1);});
function flush(){
    const w=frame?.contentWindow;
    w?.svgDesk?.finishText();
    if(w?.markdownSnapshot && active.mode!=='source' && active.richChanged){
        w.finishMarkdownFormula?.();
        const snapshot=w.markdownSnapshot();
        if(snapshot?.revision===revision)modified(active,snapshot.text);
    }
}
function clearEditor(){
    revision++;frame?.remove();frame=null;active=null;
    $('source').hidden=false;$('web').hidden=true;$('mode').hidden=true;
}
function showPDF(value=true,full=false){
    $('draft').hidden=full;
    $('reader').hidden=!value;
    $('divider').hidden=full||!value;
    $('reader').style.flex=full?'1':$('reader').dataset.flex||'1';
    $('expand').textContent=full?'写稿':'阅读';
    cm.refresh();
}
async function select(name){
    flush();
    if(!name)return;
    const id=project.id, ticket=++selection;
    if(ext(name)==='pdf'){
        const data=await api.read(id,name);
        if(project.id!==id || ticket!==selection)return;
        compileID++;building=0;busy(false);api.stop();previewTarget=null;
        showPDF(true,!active);
        return pdf.display({data,name});
    }
    showPDF(!$('reader').hidden);
    if(name===active?.name)return;
    let d=docs.get(name);
    if(!d){
        const text=await api.read(id,name);
        if(project.id!==id || ticket!==selection)return;
        const md=/\.(markdown|md)$/i.test(name),svg=ext(name)==='svg';
        d={name,text,md,svg,mode:md?'rich':'source',doc:new CodeMirror.Doc(text,md?'markdown':'stex')};
        if(text.includes('\r\n'))d.doc.lineSeparator='\r\n';
        docs.set(name,d);
    }
    clearEditor();active=d;
    $('path').textContent=name.replaceAll('/','  ›  ');$('path').title=name;
    $('tools').replaceChildren();
    cm.setOption('readOnly',false);cm.swapDoc(d.doc);
    if(cm.getValue()!==d.text)cm.setValue(d.text);
    if(ext(name)==='tex'){
        if(tex && tex!==name){
            compileID++;building=0;busy(false);api.stop();
            if(previewTarget)pdf.clear();
        }
        tex=name;
        for(const [title,key,cmd] of [['B','B','textbf'],['I','I','textit'],['H1','1','section'],['H2','2','subsection'],['H3','3','subsubsection'],['∑','M','$']]){
            $('tools').append(button(title,cmd+' (Ctrl+'+key+')',()=>format(cmd)));
        }
    }
    tree();tabs();outline();
    if(d.svg || d.md){
        $('source').hidden=d.svg || d.mode==='rich';$('web').hidden=false;
        const host=frame=document.createElement('iframe');
        host.title=d.svg?'SVG 绘图':'Markdown';
        const version=revision;
        host.onload=guarded(async ()=>{
            if(host!==frame)return;
            const w=host.contentWindow;
            if(d.svg){
                w.svgDesk.appearance(1,14,dark);
                w.svgDesk.load(d.text,version);
            } else {
                await w.updateMarkdown(d.text,dark,1,version);
                w.document.addEventListener('input',()=>{
                    if(host===frame && w.document.activeElement?.closest('.ProseMirror')){
                        d.richChanged=true;api.dirty(true);
                    }
                },true);
                if(host===frame)markdownMode(d.mode);
            }
        });
        host.src=d.svg?'svg/index.html':'md/index.html';$('web').append(host);
        if(d.md){$('mode').hidden=false;$('mode').textContent='切换视图';}
    } else {cm.refresh();cm.focus();}
}
function markdownMode(mode){
    if(!active?.md)return;
    flush();
    active.mode=mode;
    if(mode!=='rich' && cm.getValue()!==active.text)cm.setValue(active.text);
    $('source').hidden=mode==='rich';$('web').hidden=mode==='source';
    if(mode!=='source')frame.contentWindow.updateMarkdown(active.text,dark,1,++revision);
    frame.contentWindow.updateMarkdownLayout(mode,0);
    $('mode').textContent=mode==='source'?'富文本':'源码';
    cm.refresh();
}
$('mode').onclick=()=>markdownMode(active.mode==='source'?'rich':'source');
function format(cmd){
    const value=cm.getSelection(),math=cmd==='$';
    cm.replaceSelection(math?'$'+value+'$':'\\'+cmd+'{'+value+'}','end');
    if(!value)cm.execCommand('goCharLeft');
    cm.focus();
}
async function load(info){
    if(!info)return;
    if(info.id!==project?.id){
        compileID++;building=0;tex=null;previewTarget=null;clearEditor();docs.clear();pdf.clear();
        $('filter').value='';$('outline').replaceChildren();$('tools').replaceChildren();
        cm.swapDoc(new CodeMirror.Doc(''));cm.setOption('readOnly',true);
        $('path').textContent='请选择文件';busy(false);showPDF();
    }
    project=info;
    $('home').hidden=true;main.hidden=false;
    $('title').textContent=project.title;document.title=project.title+' — LaTeX Desk';
    tree();tabs();status('就绪');
    await select(info.active);
}
const open=guarded(async kind=>{flush();await load(await api.open(kind));});
const create=guarded(async ext=>{flush();await load(await api.create(project?.id,ext));});
$('folder').onclick=$('homeOpen').onclick=$('wordmark').onclick=()=>open('folder');
$('file').onclick=$('homeFile').onclick=()=>open('file');
$('homeNew').onclick=()=>create('tex');
$('new').onchange=e=>{create(e.target.value);e.target.value='';};
$('filter').oninput=tree;
$('sidebar').onclick=()=>{const bar=document.querySelector('aside');bar.hidden=!bar.hidden;cm.refresh();};
$('view').onclick=()=>showPDF($('reader').hidden);
$('expand').onclick=()=>showPDF(true,!$('draft').hidden);
$('divider').onpointerdown=e=>{e.target.setPointerCapture(e.pointerId);e.target.classList.add('drag');};
$('divider').onpointermove=e=>{
    if(!e.target.hasPointerCapture(e.pointerId))return;
    const width=Math.max(230,Math.min(innerWidth-$('draft').getBoundingClientRect().left-260,innerWidth-e.clientX-9));
    $('reader').style.flex=$('reader').dataset.flex='0 0 '+width+'px';cm.refresh();
};
$('divider').onlostpointercapture=e=>e.target.classList.remove('drag');
function busy(value){
    $('build').textContent=value?'■ 停止':'▶ 编译';
    $('build').classList.toggle('busy',value);
}
let saving=Promise.resolve();
function save(build=true){
    flush();
    if(!project)return;
    const {id}=project, name=tex;
    const batch=[...docs.values()].filter(d=>d.dirty).map(d=>[d,d.text]);
    saving=saving.then(async()=>{
        for(const [d,text] of batch) {
            await api.save(id,d.name,text);
            if(d.text===text)d.dirty=false;
        }
        if(id!==project.id)return;
        tabs();status('已保存');
        if(build && name)compile(id,name);
    }).catch(failure);
    return saving;
}
async function compile(id,name){
    const token=building=++compileID;
    busy(true);status('正在编译 '+name+' …');
    if(errorLine){errorLine.doc.removeLineClass(errorLine.line,'background','invalid');errorLine=null;}
    try {
        const result=await api.compile(id,name);
        if(token!==compileID)return;
        previewTarget=result.target;
        showPDF(true);
        await pdf.display({...result,name:result.target.replace(/\.tex$/i,'.pdf')});
        if(token===compileID)status('编译成功 · '+result.target);
    } catch(error){
        if(token!==compileID)return;
        failure(error);
        const match=error.message.match(/(?:error: )?([^\n:]+\.tex):(\d+):/i);
        const d=match && [...docs.values()].find(item=>match[1].trim().endsWith(base(item.name)));
        if(d){
            const line=Number(match[2])-1;
            errorLine={doc:d.doc,line,name:d.name};
            d.doc.addLineClass(line,'background','invalid');
            if(active===d)jump(line);
        }
    }finally{if(token===compileID){building=0;busy(false);}}
}
$('message').onclick=()=>{
    if(!details)return;
    $('errors').querySelector('pre').textContent=details;
    $('jump').hidden=!errorLine;$('errors').showModal();
};
$('dismiss').onclick=()=>$('errors').close();
$('jump').onclick=guarded(async()=>{$('errors').close();await select(errorLine.name);jump(errorLine.line);});
$('save').onclick=()=>save();
$('build').onclick=()=>building?api.stop():tex?save():status('请先打开 TeX 主文件');
window.deskKey=e=>{
    if(!(e.ctrlKey||e.metaKey)||e.altKey)return;
    const key=e.key.toLowerCase();
    if($('preferences').open)return;
    if(key===',')$('settings').click();
    else if(key==='s')save();
    else if(key==='o')open(e.shiftKey?'file':'folder');
    else if(key==='enter')$('build').click();
    else if(key==='w' && active)closeTab(active);
    else if(e.target.closest?.('.CodeMirror') && ext(active?.name||'')==='tex' && ['b','i','1','2','3','m'].includes(key))
        format(({b:'textbf',i:'textit',1:'section',2:'subsection',3:'subsubsection',m:'$'})[key]);
    else return;
    e.preventDefault();e.stopImmediatePropagation();
};
document.addEventListener('keydown',window.deskKey,true);

async function exportGraphic(data,name){
    const file=name.replace(/\.svg$/i,'.'+data.format);
    if(data.format==='svg')return api.export(file,data.source);
    const image=new Image();
    image.src='data:image/svg+xml;charset=utf-8,'+encodeURIComponent(data.source);
    await image.decode();
    const svg=new DOMParser().parseFromString(data.source,'image/svg+xml').documentElement;
    const width=svg.viewBox.baseVal.width||image.naturalWidth,height=svg.viewBox.baseVal.height||image.naturalHeight;
    const canvas=document.createElement('canvas');
    const scale=Math.min(3,7000/Math.max(width,height));
    canvas.width=Math.ceil(width*scale);canvas.height=Math.ceil(height*scale);
    canvas.getContext('2d').drawImage(image,0,0,canvas.width,canvas.height);
    const blob=await new Promise(resolve=>canvas.toBlob(resolve));
    await api.export(file,new Uint8Array(await blob.arrayBuffer()),{width,height});
}
window.editorMessage=async(w,m)=>{
    if(w!==frame?.contentWindow || !active)return;
    const d=active;
    try {
        switch(m.kind){
        case 'edit':
            if((m.version??m.revision)!==revision)return;
            modified(d,m.source??m.text);
            if(d.md){d.richChanged=true;if(d.mode==='split' && cm.getValue()!==m.text)cm.setValue(m.text);}
            break;
        case 'mode':markdownMode(m.mode);break;
        case 'error':failure(new Error(m.message));break;
        case 'save':save();break;
        case 'copyArtwork':await api.copy(m.source);break;
        case 'pasteArtwork':w.svgDesk.paste(await api.paste());break;
        case 'sampleColor':
            if(window.EyeDropper)w.svgDesk.applySampledColor(m.id,(await new EyeDropper().open()).sRGBHex);
            break;
        case 'importImage':case 'importVector':{
            const vector=m.kind==='importVector',result=await api.import(vector);
            if(result && active===d)vector?w.svgDesk.vector(result.value,result.name):await w.svgDesk.image(result.value);
            break;
        }
        case 'stencils':case 'saveStencil':case 'removeStencil':
            w.svgDesk.stencilLibrary(await api.stencils(m));break;
        case 'exportArtwork':await exportGraphic(m,d.name);break;
        case 'linkFigure':status('请用「导出 → PDF」保存插图，再在文稿中引用。');break;
        case 'context':status('Markdown 支持 Ctrl+C、Ctrl+V 和顶部格式工具栏。');break;
        }
    } catch(error){if(error.name!=='AbortError')failure(error);}
};

if(location.search==='?smoke'){
    const until=async(check,label)=>{
        for(let i=0;i<14500;i++){
            if(check())return;
            await new Promise(resolve=>setTimeout(resolve,60));
        }
        throw Error(label+' '+$('message').textContent+' '+details);
    };
    try {
        $('settings').click();
        await until(()=>$('preferences').open && !$('resourceAction').disabled,'Settings did not load');
        $('preferences').close();
        await load(await api.open('folder'));
        cm.replaceRange('% saved by smoke test\n',{line:0,ch:0});
        await save();
        if(!(await api.read(project.id,tex)).startsWith('% saved'))throw Error('save failed');
        await until(()=>document.querySelector('.paper[data-ready] canvas'),'PDF did not render');
        await select('note.md');
        await until(()=>frame.contentDocument?.querySelector('.ProseMirror h1'),'Markdown did not render');
        await select('fig.svg');
        await until(()=>frame.contentWindow.svgDesk && frame.contentDocument.querySelector('#figure').contentDocument.querySelector('svg'),'SVG did not render');
        const doc=frame.contentDocument;
        frame.contentWindow.svgDesk.paste('<svg xmlns="http://www.w3.org/2000/svg"><line x1="10" y1="10" x2="190" y2="50" stroke="black"/></svg>');
        await until(()=>active.dirty,'SVG paste failed');
        doc.getElementById('showPanel').click();
        const end=doc.getElementById('arrow-style-end');
        end.value='triangle';end.dispatchEvent(new Event('change'));
        const input=doc.getElementById('arrow-size-end');
        input.value=31;input.dispatchEvent(new Event('change'));
        await save(false);
        if(!(await api.read(project.id,'fig.svg')).includes('markerWidth="31"'))throw Error('SVG did not save arrow');
        await api.smoke('');
    }catch(e){await api.smoke(String(e)+' '+e.stack);}
}
