import {commands,matchCommand,editLines,locationOf,diagnostics} from './source-commands.mjs';
import * as pdf from './pdf.js';
const $=id=>document.getElementById(id);
const api=window.desk, main=document.querySelector('main'),docs=new Map();
let selection=0,project,active,frame,revision=0,building=0,compileID=0,tex,previewTarget,details='',outlineTimer;
let issues=[],issueIndex=-1;
const systemTheme=matchMedia('(prefers-color-scheme:dark)');
let dark;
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
    const choice=localStorage.theme||'system';
    dark=choice==='system'?systemTheme.matches:choice==='dark';
    document.documentElement.classList.toggle('dark',dark);
    for(const b of $('themes').children)b.setAttribute('aria-pressed',String(b.dataset.choice===choice));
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
function setTheme(choice){
    flush();
    localStorage.theme=choice;
    updateTheme();
}
$('theme').onclick=()=>setTheme(dark?'light':'dark');
for(const b of $('themes').children)b.onclick=()=>setTheme(b.dataset.choice);
systemTheme.addEventListener('change',()=>{if(!localStorage.theme||localStorage.theme==='system'){flush();updateTheme();}});
const fileIcon=file=>({tex:'Σ',md:'#',markdown:'#',svg:'◇',pdf:'▤',bib:'❞'})[ext(file)]||'·';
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
        const b=button(base(file),file,()=>select(file));
        b.dataset.icon=fileIcon(file);
        b.dataset.file=file;b.classList.toggle('active',file===active?.name);parent.append(b);
    }
}
function tabs(){
    $('tabs').replaceChildren();
    for(const d of docs.values()){
        const tab=document.createElement('div');
        tab.className='tab';
        tab.classList.toggle('active',d===active);
        const b=button(base(d.name),d.name,()=>select(d.name));
        b.dataset.icon=fileIcon(d.name);
        if(d===active)b.setAttribute('aria-current','page');
        const close=button('×','关闭 '+base(d.name),()=>closeTab(d));
        close.className='close';
        close.setAttribute('aria-label',close.title);
        tab.append(b);
        if(d.dirty){
            const dot=document.createElement('span');
            dot.textContent='•';dot.title='未保存';tab.append(dot);
        }
        tab.append(close);$('tabs').append(tab);
        if(active===d)tab.scrollIntoView({block:'nearest',inline:'nearest'});
    }
    api.dirty([...docs.values()].some(d=>d.dirty));
}
function closeTab(d){
    flush();
    if(d.dirty && !confirm('放弃 '+base(d.name)+' 未保存的修改？'))return;
    const adjacent=[...docs.keys()], index=adjacent.indexOf(d.name);
    docs.delete(d.name);
    if(d.name===tex){
        compileID++;building=0;busy(false);api.stop();
        if(previewTarget)pdf.clear();
        previewTarget=null;
        tex=[...docs.keys()].reverse().find(name=>ext(name)==='tex');
        clearIssues();
    }
    if(d===active){
        clearEditor();
        const prev=adjacent[index+1]||adjacent[index-1];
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
        const depth=markdown?m[1].length-1:m[1].split('sub').length-1;
        b.style.paddingLeft=(8+12*depth)+'px';
        b.dataset.depth=depth;
        $('outline').append(b);
    }
}
function jump(line){cm.focus();cm.setCursor(line,0);cm.scrollIntoView({line,ch:0},120);}
function modified(d,text){
    if(!d||d.text===text)return;
    d.text=text;
    const dirty=text!==d.saved;
    if(dirty!==d.dirty){d.dirty=dirty;tabs();}
    clearTimeout(outlineTimer);outlineTimer=setTimeout(outline,250);
}
cm.on('change',()=>{
    if(!active || active.doc!==cm.getDoc())return;
    const value=cm.getValue();
    modified(active,value);
    if(active.mode==='split' && frame?.contentWindow?.updateMarkdown)frame.contentWindow.updateMarkdown(value,dark,1,++revision);
});
const graphemes = new Intl.Segmenter(undefined,{granularity:'grapheme'});
function updatePosition(){
    const position=$('position');
    position.disabled=!active || $('source').hidden || $('draft').hidden;
    if(position.disabled){position.textContent='';return;}
    const loc=cm.getCursor('from');
    const prefix=cm.getLine(loc.line).slice(0,loc.ch);
    const col=/[^\x00-\x7F]/.test(prefix)?Array.from(graphemes.segment(prefix)).length:prefix.length;
    position.textContent='行 '+(loc.line+1)+'　列 '+(col+1);
}
cm.on('cursorActivity',updatePosition);
cm.on('gutterClick',(_,line,gutter,event)=>{
    if(gutter!=='CodeMirror-linenumbers'||event.button!==0)return;
    cm.focus();
    const start=event.shiftKey?Math.min(line,cm.getCursor('from').line):line;
    const to=cm.getCursor('to');
    const end=event.shiftKey?Math.max(line,to.line-Number(!to.ch&&cm.somethingSelected())):line;
    cm.setSelection({line:start,ch:0},end===cm.lastLine()?{line:end,ch:cm.getLine(end).length}:{line:end+1,ch:0});
});
function goToLine(){
    if($('position').disabled)return;
    $('goTitle').textContent='跳转到行或列（共 '+cm.lineCount()+' 行）';
    $('goInput').value=String(cm.getCursor().line+1);
    $('goInput').setCustomValidity('');
    $('goDialog').showModal();
    $('goInput').select();
}
$('position').onclick=goToLine;
$('goInput').oninput=()=>$('goInput').setCustomValidity('');
$('goCancel').onclick=()=>$('goDialog').close();
$('goDialog').onclose=()=>cm.focus();
$('goForm').onsubmit=e=>{
    e.preventDefault();
    const input=$('goInput'),loc=locationOf(input.value,cm.lineCount());
    if(!loc){input.setCustomValidity('请输入有效行号，或行号和列号，例如 12:5');input.reportValidity();return;}
    const row=cm.getLine(loc.line);
    loc.ch=Array.from(graphemes.segment(row))[loc.ch]?.index??row.length;
    $('goDialog').close();
    cm.setCursor(loc);cm.scrollIntoView(loc,100);
};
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
    revision++;frame?.remove();frame=null;active=null;updatePosition();
    $('source').hidden=false;$('web').hidden=true;$('mode').hidden=true;
}
function showPDF(value=true,full=false){
    $('draft').hidden=full;
    $('reader').hidden=!value;
    $('divider').hidden=full||!value;
    $('reader').style.flex=full?'1':$('reader').dataset.flex||'1';
    $('expand').textContent=full?'写稿':'阅读';
    cm.refresh();updatePosition();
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
        const raw=await api.read(id,name);
        const text=raw.replace(/\r\n/g,'\n');
        if(project.id!==id || ticket!==selection)return;
        const md=/\.(markdown|md)$/i.test(name),svg=ext(name)==='svg';
        d={name,text,saved:text,dirty:false,crlf:raw.includes('\r\n'),md,svg,mode:md?'rich':'source',doc:new CodeMirror.Doc(text,md?'markdown':'stex')};
        docs.set(name,d);
    }
    clearEditor();active=d;
    $('path').textContent=name.replaceAll('/','  ›  ');$('path').title=name;
    $('tools').replaceChildren();
    cm.setOption('readOnly',false);cm.swapDoc(d.doc);
    markIssues(d);
    if(cm.getValue()!==d.text)cm.setValue(d.text);
    if(ext(name)==='tex'){
        if(tex && tex!==name){
            compileID++;building=0;busy(false);api.stop();
            if(previewTarget)pdf.clear();
        }
        tex=name;
    }
    if(isTeXSource()){
        const menu=document.createElement('select');
        menu.title='源码操作与快捷键';menu.setAttribute('aria-label',menu.title);
        menu.add(new Option('⋯',''));
        for(const {id,hint,label} of commands){
            if(label){
                const item=button(label,hint,()=>runSourceCommand(id));
                item.className='desk-tool-button';
                item.dataset.action=id;
                item.setAttribute('aria-label',hint);
                $('tools').append(item);
            }
            menu.add(new Option(hint,id));
        }
        menu.onchange=()=>{const id=menu.value;menu.value='';if(id)runSourceCommand(id);};
        $('tools').append(menu);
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
    } else {cm.refresh();cm.focus();}
    updatePosition();
}
function markdownMode(mode){
    if(!active?.md)return;
    flush();
    active.mode=mode;
    if(mode!=='rich' && cm.getValue()!==active.text)cm.setValue(active.text);
    $('source').hidden=mode==='rich';$('web').hidden=mode==='source';
    if(mode!=='source')frame.contentWindow.updateMarkdown(active.text,dark,1,++revision);
    frame.contentWindow.updateMarkdownLayout(mode,0);
    // The Markdown toolbar is available directly in rich and split modes.
    $('mode').hidden=mode!=='source';
    $('mode').textContent='富文本';
    cm.refresh();updatePosition();
}
$('mode').onclick=()=>markdownMode(active.mode==='source'?'rich':'source');
function isTeXSource(){
    return active && /\.(tex|sty|cls|bst|bib)$/i.test(active.name);
}
function runSourceCommand(cmd){
    if(!active || $('source').hidden || $('draft').hidden)return;
    if(cmd==='go'){goToLine();return;}
    cm.focus();
    if(!['textbf','textit','underline','section','subsection','subsubsection','$'].includes(cmd)){
        editLines(cm,cmd);
        return;
    }
    if(cm.listSelections().length!==1)return;
    const from=cm.indexFromPos(cm.getCursor('from')),to=cm.indexFromPos(cm.getCursor('to'));
    const head=cmd==='$'?'$':'\\'+cmd+'{',tail=cmd==='$'?'$':'}';
    const value=cm.getSelection(),text=cm.getValue();
    const headings=['section','subsection','subsubsection'];
    const prefixes=headings.includes(cmd)?headings.map(level=>'\\'+level+'{'):[head];
    const outer=text.slice(to,to+tail.length)===tail &&
        prefixes.find(prefix=>from>=prefix.length && text.slice(from-prefix.length,from)===prefix);
    const remove=outer===head;
    const begin=from-(outer?outer.length:0);
    const inner=begin+(remove?0:head.length);
    cm.operation(()=>{
        cm.replaceRange(remove?value:head+value+tail,cm.posFromIndex(begin),
                        cm.posFromIndex(outer?to+tail.length:to),'desk.format');
        cm.setSelection(cm.posFromIndex(inner),cm.posFromIndex(inner+value.length));
    });
}
async function load(info){
    if(!info)return;
    if(info.id!==project?.id){
        clearIssues();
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
            if(project.id!==id || docs.get(d.name)!==d)return;
            await api.save(id,d.name,d.crlf?text.replace(/\r?\n/g,'\r\n'):text);
            d.saved=text;
            d.dirty=d.text!==text;
        }
        if(id!==project.id)return;
        tabs();status('已保存');
        if(build && name && name===tex && docs.has(name))compile(id,name);
    }).catch(failure);
    return saving;
}
function clearIssues(){
    for(const issue of issues){
        if(issue.marker)issue.doc.removeLineClass(issue.marker,'background','invalid');
    }
    issues=[];issueIndex=-1;
}
function markIssues(d){
    for(const issue of issues){
        if(issue.name!==d.name || !issue.error || issue.doc===d.doc || issue.line>=d.doc.lineCount())continue;
        issue.doc=d.doc;
        issue.marker=d.doc.addLineClass(issue.line,'background','invalid');
    }
}
async function stepIssue(delta){
    if(!issues.length)return;
    issueIndex=issueIndex<0?(delta<0?issues.length-1:0):(issueIndex+delta+issues.length)%issues.length;
    const issue=issues[issueIndex];
    if(active?.name!==issue.name)await select(issue.name);
    if(active?.name!==issue.name || issues[issueIndex]!==issue)return;
    const line=issue.marker?issue.doc.getLineNumber(issue.marker):issue.line;
    if(line==null || line>=cm.lineCount())return;
    jump(line);
    status('诊断 '+(issueIndex+1)+'/'+issues.length+' · '+issue.message,details);
}
async function compile(id,name){
    const token=building=++compileID;
    busy(true);status('正在编译 '+name+' …');
    clearIssues();
    try {
        const result=await api.compile(id,name);
        if(token!==compileID)return;
        previewTarget=result.target;
        showPDF(true);
        await pdf.display({...result,name:result.target.replace(/\.tex$/i,'.pdf')});
        if(token===compileID){
            issues=diagnostics(result.log||'',project.files);
            status('编译成功 · '+result.target+(issues.length?' · '+issues.length+' 条诊断':''),result.log);
        }
    } catch(error){
        if(token!==compileID)return;
        failure(error);
        issues=diagnostics(error.message,project.files);
        for(const d of docs.values())markIssues(d);
        if(issues.length && active?.name===issues[0].name)await stepIssue(1);
    }finally{if(token===compileID){building=0;busy(false);}}
}
$('message').onclick=()=>{
    if(!details)return;
    $('errors').querySelector('pre').textContent=details;
    $('jump').hidden=!issues.length;$('errors').showModal();
};
$('dismiss').onclick=()=>$('errors').close();
$('jump').onclick=guarded(async()=>{$('errors').close();await stepIssue(0);});
$('save').onclick=()=>save();
$('build').onclick=()=>building?api.stop():tex?save():status('请先打开 TeX 主文件');
window.deskKey=e=>{
    if(e.isComposing || e.defaultPrevented || document.querySelector('dialog[open]'))return;
    if(e.key==='F8' && !e.altKey && !e.ctrlKey && !e.metaKey && issues.length){
        e.preventDefault();e.stopImmediatePropagation();
        stepIssue(e.shiftKey?-1:1).catch(failure);return;
    }
    const source=active && cm.hasFocus() && !$('draft').hidden && !$('source').hidden &&
        e.target.closest?.('.CodeMirror') && !e.target.closest('.CodeMirror-dialog');
    const cmd=source && matchCommand(e,cm.somethingSelected());
    if(cmd && (isTeXSource() || ['go','indent','outdent','select','delete','moveUp','moveDown','copyUp','copyDown'].includes(cmd))){
        if(!e.repeat || !['comment','go'].includes(cmd))runSourceCommand(cmd);
    }else{
        if(e.ctrlKey && e.altKey && !e.shiftKey && e.key.toLowerCase()==='o' && !e.getModifierState('AltGraph')){
            e.preventDefault();e.stopImmediatePropagation();open('file');return;
        }
        if(!(e.ctrlKey||e.metaKey)||e.altKey)return;
        const key=e.key.toLowerCase();
        if(key===','&&!e.shiftKey)$('settings').click();
        else if(key==='s'&&!e.shiftKey)save();
        else if(key==='o')open(e.shiftKey?'file':'folder');
        else if(key==='enter'&&!e.shiftKey)$('build').click();
        else if(key==='w' && active&&!e.shiftKey)closeTab(active);
        else return;
    }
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
        const toolbarHeight=$('tools').offsetHeight;
        const verifyToolbar=()=>{
            const bar=frame.contentDocument.querySelector('.desk-editor-toolbar');
            if(!bar || bar.offsetHeight!==toolbarHeight || !toolbarHeight)throw Error('Editor toolbar height mismatch');
        };
        if($('tabs').offsetHeight!==$('pdfbar').offsetHeight)throw Error('Misaligned tab strips');
        const original=cm.getValue();
        cm.setSelection({line:0,ch:0},{line:1,ch:0});
        runSourceCommand('comment');
        if(cm.getValue()!=='% '+original)throw Error('Comment touched the next line');
        cm.undo();
        if(cm.getValue()!==original || active.dirty)throw Error('Comment undo failed');
        cm.setSelection({line:0,ch:0},{line:1,ch:0});
        runSourceCommand('indent');runSourceCommand('outdent');
        if(cm.getValue()!==original)throw Error('Indent round trip failed');
        cm.setCursor(0,2);runSourceCommand('copyDown');runSourceCommand('delete');
        if(cm.getValue()!==original)throw Error('Copy/delete failed');
        cm.setCursor(0,1);runSourceCommand('moveDown');runSourceCommand('moveUp');
        if(cm.getValue()!==original)throw Error('Line move failed');
        cm.setSelection({line:0,ch:0},{line:0,ch:3});
        runSourceCommand('textbf');runSourceCommand('textbf');
        if(cm.getValue()!==original)throw Error('Format toggle failed');
        runSourceCommand('section');runSourceCommand('subsection');runSourceCommand('subsection');
        if(cm.getValue()!==original)throw Error('Heading conversion failed');
        cm.replaceRange('% saved by smoke test\n',{line:0,ch:0});
        await save();
        const saved=await api.read(project.id,tex);
        if(!saved.startsWith('% saved')||/(?<!\r)\n/.test(saved))throw Error('CRLF save failed');
        await until(()=>document.querySelector('.paper[data-ready] canvas'),'PDF did not render');
        await select('note.md');
        await until(()=>frame.contentDocument?.querySelector('.ProseMirror h1'),'Markdown did not render');
        verifyToolbar();
        if(!$('mode').hidden)throw Error('Duplicate mode picker');
        markdownMode('source');
        if($('mode').hidden)throw Error('Missing return to rich text');
        $('mode').click();
        verifyToolbar();
        await select('fig.svg');
        await until(()=>frame.contentWindow.svgDesk && frame.contentDocument.querySelector('#figure').contentDocument.querySelector('svg'),'SVG did not render');
        verifyToolbar();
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
