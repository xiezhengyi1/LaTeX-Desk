import {getDocument, GlobalWorkerOptions, TextLayer} from './pdf/pdf.min.mjs';
GlobalWorkerOptions.workerSrc=new URL('./pdf/pdf.worker.min.mjs',location.href).href;
const pages=document.querySelector('#pages'),emptyPDF=document.querySelector('#emptyPDF');
let pdf,scale=1,generation=0,serial=0,observer,contents;
export function clear(){
    serial++;generation++;observer?.disconnect();pdf?.destroy();pdf=null;contents=null;
    pages.replaceChildren(emptyPDF);
    document.querySelector('#export').disabled=true;
    document.querySelector('#pdfname').textContent='PDF 预览';
}
export async function display(item){
    if(item.hash && item.hash===contents?.hash && item.name===contents.name)return;
    const ticket=++serial;
    const folder=new URL('./pdf/',location.href).href;
    const next=await getDocument({data:item.data.slice(),cMapUrl:folder+'cmaps/',cMapPacked:true,
        standardFontDataUrl:folder+'standard_fonts/',wasmUrl:folder+'wasm/',iccUrl:folder+'iccs/',isEvalSupported:false}).promise;
    if(ticket!==serial){await next.destroy();return;}
    const same=contents?.name===item.name;
    pdf?.destroy();pdf=next;contents=item;
    document.querySelector('#pdfname').textContent=item.name+' · '+pdf.numPages+' 页';
    document.querySelector('#export').disabled=false;
    await layout(same?scale:null,same);
}
async function layout(requested,keep=true){
    if(!pdf)return;
    const token=++generation,doc=pdf;
    const ratio=keep?pages.scrollTop/Math.max(1,pages.scrollHeight):0;
    const first=await doc.getPage(1);
    if(token!==generation)return;
    scale=requested??Math.max(.15,(pages.clientWidth-28)/first.getViewport({scale:1}).width);
    const bounds=first.getViewport({scale});
    const zoom=scale;
    document.querySelector('#fit').textContent=Math.round(100*scale)+'%';
    observer?.disconnect();pages.replaceChildren();
    const jobs=new Map();
    async function paint(box){
        const task={};jobs.set(box,task);
        try {
            const page=await doc.getPage(Number(box.dataset.page));
            if(token!==generation || jobs.get(box)!==task)return;
            const viewport=page.getViewport({scale:zoom});
            box.style.width=viewport.width+'px';box.style.height=viewport.height+'px';
            const canvas=document.createElement('canvas'), layer=document.createElement('div');
            layer.className='textLayer';box.append(canvas,layer);
            const d=Math.min(2,devicePixelRatio,Math.sqrt(14000000/(viewport.width*viewport.height)));
            canvas.width=Math.ceil(viewport.width*d);canvas.height=Math.ceil(viewport.height*d);
            task.render=page.render({canvas,viewport,transform:[d,0,0,d,0,0]});
            task.layer=new TextLayer({container:layer,viewport,textContentSource:page.streamTextContent()});
            await Promise.all([task.render.promise,task.layer.render()]);
            if(jobs.get(box)===task)box.dataset.ready='1';
        } catch(error) {if(token===generation && jobs.get(box)===task)box.textContent=error.message;}
    }
    observer=new IntersectionObserver(entries=>{
        if(token!==generation)return;
        for(const {target,isIntersecting} of entries){
            if(isIntersecting && !jobs.has(target))paint(target);
            if(!isIntersecting && jobs.has(target)){
                const task=jobs.get(target);jobs.delete(target);task.render?.cancel();task.layer?.cancel();
                target.replaceChildren();delete target.dataset.ready;
            }
        }
    },{root:pages,rootMargin:'700px 0px'});
    for(let num=1;num<=doc.numPages;num++){
        const box=document.createElement('div');box.className='paper';box.dataset.page=num;
        box.style.width=bounds.width+'px';box.style.height=bounds.height+'px';
        box.style.setProperty('--total-scale-factor',zoom);
        pages.append(box);observer.observe(box);
    }
    pages.scrollTop=ratio*pages.scrollHeight;
}
function zoom(delta){layout(Math.max(.12,Math.min(6,scale*delta)));}
pages.addEventListener('wheel',event=>{
    if(event.ctrlKey){event.preventDefault();zoom(event.deltaY>0?1/1.05:1.05);}
    else if(event.shiftKey && !event.deltaX){event.preventDefault();pages.scrollLeft+=event.deltaY;}
},{passive:false});
document.querySelector('#fit').onclick=()=>layout(null);
document.querySelector('#less').onclick=()=>zoom(1/1.12);
document.querySelector('#more').onclick=()=>zoom(1.12);
document.querySelector('#export').onclick=()=>contents && window.desk.export(contents.name,contents.data).catch(e=>alert(e.message));
