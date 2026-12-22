const {app,BrowserWindow,Menu,dialog,protocol,net,ipcMain,clipboard,session}=require('electron');
const fs=require('node:fs');
const path=require('node:path');
const {pathToFileURL}=require('node:url');
const {randomUUID}=require('node:crypto');
const {Project,compile}=require('./project.cjs');
const {TeXResources}=require('./tex-resources.cjs');
const smoke=process.argv.includes('--smoke');
app.setName('LaTeX Desk');
const resources=new TeXResources(path.join(app.getPath('userData'),'TeX'));
handle('resources',async action=>{
    if(action==='download')resources.start();
    if(action==='cancel')resources.cancel();
    if(action==='remove' && resources.installed && !resources.task){
        const result=await dialog.showMessageBox(win,{type:'question',message:'将完整离线包移到回收站？',
            detail:'下次编译会按需下载缺少的资源，已有按需缓存将保留。',buttons:['取消','移到回收站'],cancelId:0,defaultId:0});
        if(result.response===1)await require('electron').shell.trashItem(resources.file);
    }
    return resources.status();
});
const origin='desk://local/';
let win,project,dirty=false,job,fixture;
protocol.registerSchemesAsPrivileged([{scheme:'desk',privileges:{standard:true,secure:true,supportFetchAPI:true,corsEnabled:true}}]);
function handle(name,fn) {
    ipcMain.handle('desk:'+name,(event,...args)=>{
        if(event.senderFrame!==win.webContents.mainFrame || !event.senderFrame.url.startsWith(origin))throw Error('无效窗口');
        return fn(...args);
    });
}
function current(id) {
    if(project?.id!==id || !project)throw Error('项目已切换');
    return project;
}
function info(active) {
    return {id:project.id,title:path.basename(project.root),files:project.list(),active,smoke};
}
function closeOK() {
    return !dirty || dialog.showMessageBoxSync(win,{type:'warning',message:'有未保存的修改，是否放弃？',buttons:['取消','放弃修改'],cancelId:0,defaultId:0})===1;
}
handle('open',async kind=>{
    if(!closeOK())return;
    const folder=kind==='folder';
    let chosen;
    if(smoke) chosen=fixture;
    else {
        const result=await dialog.showOpenDialog(win,{properties:[folder?'openDirectory':'openFile'],
            filters:folder?[]:[{name:'论文及插图',extensions:['tex','md','markdown','svg','pdf','bib','sty','cls','txt']}]});
        if(result.canceled)return;
        chosen=result.filePaths[0];
    }
    const next=new Project(folder?chosen:path.dirname(chosen));
    const files=next.list();
    job?.abort();
    project=next;
    dirty=false;
    return info(folder?(files.find(n=>/^main\.tex$/i.test(n))||files.find(n=>/\.tex$/i.test(n))||files[0]):path.basename(chosen));
});
handle('dirty',value=>{dirty=Boolean(value);});
handle('list',id=>current(id).list());
handle('read',(id,name)=>current(id).read(name));
handle('save',(id,name,text)=>current(id).save(name,text));
handle('create',async (id,ext)=>{
    const templates={tex:'\\documentclass{article}\n\\begin{document}\nHello, LaTeX Desk!\n\\end{document}\n',
        svg:'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 960 540"></svg>',md:'# 标题\n'};
    if(!Object.hasOwn(templates,ext))return;
    const folder=project?.root || app.getPath('documents');
    const result=await dialog.showSaveDialog(win,{defaultPath:path.join(folder,'untitled.'+ext),filters:[{name:ext,extensions:[ext]}]});
    if(result.canceled)return;
    const file=result.filePath;
    if(!file.toLowerCase().endsWith('.'+ext))throw Error('扩展名应为 .'+ext);
    let name=path.relative(folder,file).split(path.sep).join('/');
    const outside=!project || name.startsWith('../') || path.isAbsolute(name);
    if(outside && !closeOK())return;
    fs.writeFileSync(file,templates[ext],{flag:'wx'});
    if(outside) {
        job?.abort();project=new Project(path.dirname(file));dirty=false;
        name=path.basename(file);
    } else current(id);
    return info(name);
});
handle('compile',async (id,name)=>{
    const active=current(id);
    job?.abort();
    const task=new AbortController();
    job=task;
    const engine=app.isPackaged?path.join(process.resourcesPath,'tectonic.exe'):(process.env.TECTONIC_BIN||'tectonic');
    const bundle=(!app.isPackaged && process.env.TEX_BUNDLE) || resources.installed;
    try{return await compile(active,name,engine,bundle,task.signal,file=>{
        if(job===task && !win.isDestroyed())win.webContents.send('desk:downloading',file);
    });}
    finally{if(job===task)job=null;}
});
handle('stop',()=>job?.abort());
handle('copy',text=>clipboard.writeText(text));
handle('paste',()=>clipboard.readText());
handle('stencils',message=>{
    const file=path.join(app.getPath('userData'),'Stencils.json');
    const entries=fs.existsSync(file)?JSON.parse(fs.readFileSync(file,'utf8')):[];
    if(message.kind!=='stencils'){
        const i=entries.findIndex(item=>item.id===message.id);
        if(!message.id && message.svg) entries.unshift({id:randomUUID(),name:message.name,svg:message.svg});
        else if(i>=0 && message.kind==='removeStencil')entries.splice(i,1);
        else if(i>=0)entries[i].name=message.name;
        fs.writeFileSync(file+'.tmp',JSON.stringify(entries));
        fs.renameSync(file+'.tmp',file);
    }
    return JSON.stringify(entries);
});
handle('import',async vector=>{
    const result=await dialog.showOpenDialog(win,{properties:['openFile'],filters:[{name:'插图',extensions:vector?['svg']:['png','jpg','jpeg','gif','webp']}]});
    if(result.canceled)return;
    const file=result.filePaths[0];
    const bytes=fs.readFileSync(file);
    const type=path.extname(file).slice(1).toLowerCase().replace(/^jpg$/,'jpeg');
    return {name:path.basename(file),value:vector?bytes.toString('utf8'):'data:image/'+type+';base64,'+bytes.toString('base64')};
});
handle('export',async (name,data,dimensions)=>{
    const ext=path.extname(name).slice(1).toLowerCase();
    if(!['pdf','png','svg'].includes(ext))throw Error('导出格式无效');
    const result=await dialog.showSaveDialog(win,{defaultPath:path.basename(name),filters:[{name:ext.toUpperCase(),extensions:[ext]}]});
    if(result.canceled)return;
    if(path.extname(result.filePath).toLowerCase()!=='.'+ext)throw Error('请保留扩展名 .'+ext);
    if(dimensions && ext==='pdf') {
        const output=new BrowserWindow({show:false,webPreferences:{javascript:false,sandbox:true}});
        try {
            const html='<style>@page{margin:0}body{margin:0}img{width:100%;height:100%}</style><img src="data:image/png;base64,'+Buffer.from(data).toString('base64')+'">';
            await output.loadURL('data:text/html;charset=utf-8,'+encodeURIComponent(html));
            data=await output.webContents.printToPDF({printBackground:true,pageSize:{width:dimensions.width/96,height:dimensions.height/96}});
        } finally {output.destroy();}
    }
    fs.writeFileSync(result.filePath,Buffer.from(data));
});
function done(code,message) {
    console.log(message);
    if(smoke && process.env.DESK_TEST_LOG)fs.writeFileSync(process.env.DESK_TEST_LOG,message);
    if(fixture)fs.rmSync(fixture,{recursive:true,force:true,maxRetries:3});
    app.exit(code);
}
handle('smoke',error=>{if(smoke)done(error?1:0,error||'LaTeX Desk smoke OK');});
app.whenReady().then(async ()=>{
    protocol.handle('desk',request=>{
        const url=new URL(request.url);
        const parts=decodeURIComponent(url.pathname).slice(1).split('/');
        if(url.host!=='local'||parts.some(p=>!/^[\w.-]+$/.test(p)||p==='..'))return new Response('',{status:403});
        const file=path.join(__dirname,'ui',...parts);
        if(!fs.existsSync(file) || !fs.statSync(file).isFile()){
            if(smoke)console.log('Missing resource:',url.pathname);
            return new Response('',{status:404});
        }
        return net.fetch(pathToFileURL(file).href);
    });
    session.defaultSession.setPermissionRequestHandler((_,__,cb)=>cb(false));
    Menu.setApplicationMenu(null);
    if(smoke){
        fixture=fs.mkdtempSync(path.join(app.getPath('temp'),'desk-smoke-'));
        fs.writeFileSync(path.join(fixture,'main.tex'),'\\documentclass{article}\r\n\\begin{document}Test $x^2$\\end{document}\r\n');
        fs.writeFileSync(path.join(fixture,'note.md'),'# Hello\n');
        fs.writeFileSync(path.join(fixture,'fig.svg'),'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 220"></svg>');
        setTimeout(()=>done(1,'smoke timeout'),900000);
    }
    win=new BrowserWindow({width:1360,height:860,minWidth:840,minHeight:510,show:!smoke,
        icon:path.join(__dirname,'ui','icon.png'),backgroundColor:'#edf0f6',
        webPreferences:{sandbox:true,contextIsolation:true,nodeIntegration:false,preload:path.join(__dirname,'preload.cjs')}});
    win.webContents.setWindowOpenHandler(()=>({action:'deny'}));
    win.webContents.on('will-navigate',event=>event.preventDefault());
    if(smoke)win.webContents.on('console-message',event=>console.log(event.message));
    win.on('close',event=>{if(!closeOK())event.preventDefault();else job?.abort();});
    await win.loadURL(origin+'index.html'+(smoke?'?smoke':''));
}).catch(error=>done(1,String(error)));
app.on('window-all-closed',async ()=>{
    resources.cancel();
    await resources.task;
    app.quit();
});
