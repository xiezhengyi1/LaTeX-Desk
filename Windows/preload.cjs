const {contextBridge,ipcRenderer}=require('electron');
const calls=['resources','open','list','read','save','create','compile','stop','export','import','stencils','copy','paste','dirty','smoke'];
const bridge={onDownload:callback=>{ipcRenderer.on('desk:downloading',(_,file)=>callback(file));}};
for (const name of calls) bridge[name]=(...args)=>ipcRenderer.invoke('desk:'+name,...args);
contextBridge.exposeInMainWorld('desk',bridge);
