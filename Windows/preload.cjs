const {contextBridge,ipcRenderer}=require('electron');
const calls=['open','list','read','save','create','compile','stop','export','import','stencils','copy','paste','dirty','smoke'];
const bridge={};
for (const name of calls) bridge[name]=(...args)=>ipcRenderer.invoke('desk:'+name,...args);
contextBridge.exposeInMainWorld('desk',bridge);
