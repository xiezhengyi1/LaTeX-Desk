// Keep bindings, toolbar hints and menu actions in one catalogue.
export const commands = [
    ['comment','切换行注释','Ctrl+/','%'],
    ['indent','增加缩进','Ctrl+]'],
    ['outdent','减少缩进','Ctrl+['],
    ['select','选中整行','Ctrl+L'],
    ['moveUp','向上移动行','Alt+ArrowUp'],
    ['moveDown','向下移动行','Alt+ArrowDown'],
    ['copyUp','向上复制行','Alt+Shift+ArrowUp'],
    ['copyDown','向下复制行','Alt+Shift+ArrowDown'],
    ['delete','删除整行','Ctrl+Shift+K'],
    ['go','跳转到行或列…','Ctrl+G'],
    ['textbf','加粗','Ctrl+B','B'],
    ['textit','斜体','Ctrl+I','I'],
    ['underline','下划线','Ctrl+U','U'],
    ['section','节标题','Ctrl+1','H1'],
    ['subsection','小节标题','Ctrl+2','H2'],
    ['subsubsection','三级标题','Ctrl+3','H3'],
    ['$','行内公式','Ctrl+M','∑'],
    ['itemize','无序列表','Ctrl+Shift+U'],
    ['enumerate','有序列表','Ctrl+Shift+O']
].map(([id,title,key,label])=>({id,title,key,label,hint:title+'　'+key.replace('ArrowUp','↑').replace('ArrowDown','↓')}));

export function matchCommand(event, selected) {
    if(event.isComposing || event.getModifierState?.('AltGraph'))return;
    if(!(event.ctrlKey||event.metaKey||event.altKey)) {
        if(event.key==='Tab' && (selected||event.shiftKey))return event.shiftKey?'outdent':'indent';
        if(event.key==='Enter'&&!event.shiftKey&&!selected)return 'newline';
        return;
    }
    const key=(event.ctrlKey||event.metaKey?'Ctrl+':'')+(event.altKey?'Alt+':'')+
        (event.shiftKey?'Shift+':'')+(event.key.length===1?event.key.toUpperCase():event.key);
    return commands.find(c=>c.key===key)?.id;
}

export function prefixEdits(lines, action) {
    const content=lines.filter(line=>/[^ \t]/.test(line));
    const remove=content.length>0 && content.every(line=>/^[ \t]*%/.test(line));
    return lines.map(line=>{
        if(action==='indent')return {pos:0,cut:0,add:line||lines.length===1?'  ':''};
        if(action==='outdent')return {pos:0,cut:line.match(/^(?: {1,2}|\t)/)?.[0].length||0,add:''};
        const pos=line.match(/^[ \t]*/)[0].length;
        if(pos===line.length && lines.length>1)return {pos,cut:0,add:''};
        return remove?{pos,cut:line[pos+1]===' '?2:1,add:''}:{pos,cut:0,add:'% '};
    });
}

export function breakLine(before, after) {
    const indent=before.match(/^[ \t]*/)[0];
    const env=before.match(/^[ \t]*\\begin\{([^{}]+)\}[ \t]*$/)?.[1];
    if(env)return {insert:indent+'  ',suffix:after.startsWith('\\end{'+env+'}')?'\n'+indent:''};
    if(!after && /^[ \t]*\\item [ \t]*\S/.test(before))return {insert:indent+'\\item ',suffix:''};
    return {insert:indent,suffix:''};
}

export function locationOf(value,count) {
    const match=value.trim().match(/^(\d+)(?:[:：](\d+))?$/);
    if(!match || +match[1]<1 || +match[1]>count || +match[2]===0)return;
    return {line:Number(match[1])-1,ch:Number(match[2]||1)-1};
}

const at=(line,ch=0)=>({line,ch});

// One replaceRange per command preserves the undo boundary and does not reset scrolling.
export function editLines(cm, action) {
    if(cm.listSelections().length!==1)return;
    const from=cm.getCursor('from'),to=cm.getCursor('to'),backwards=cm.getCursor('head').line===from.line&&cm.getCursor('head').ch===from.ch;
    const start=from.line, last=cm.lastLine();
    const end=to.line>start && !to.ch ? to.line-1 : to.line;
    const finish=line=>at(line,cm.getLine(line).length);
    const rows=cm.getRange(at(start),finish(end),false);
    const block=rows.join('\n');
    const select=(a,b)=>backwards?cm.setSelection(b,a):cm.setSelection(a,b);
    function shift(delta) {
        const move=p=>p.line+delta>cm.lastLine()?finish(cm.lastLine()):at(p.line+delta,p.ch);
        select(move(from),move(to));
    }
    cm.operation(()=>{
        if(action==='select'){
            let next=end+1;
            if(!from.ch && !to.ch && to.line===next)next++;
            cm.setSelection(at(start),next>last?finish(last):at(next));
        }else if(action==='newline'){
            const row=cm.getLine(start);
            const {insert,suffix}=breakLine(row.slice(0,from.ch),row.slice(from.ch));
            cm.replaceRange('\n'+insert+suffix,from,from,'desk.newline');
            cm.setCursor(start+1,insert.length);
        }else if(action==='delete'){
            const a=end===last && start>0?finish(start-1):at(start);
            cm.replaceRange('',a,end<last?at(end+1):finish(end),'desk.delete');
            cm.setCursor(a);
        }else if(action==='copyUp'||action==='copyDown'){
            cm.replaceRange(block+'\n',at(start),at(start),'desk.copy');
            shift(action==='copyDown'?rows.length:0);
        }else if(action==='moveUp'){
            if(!start)return;
            cm.replaceRange(block+'\n'+cm.getLine(start-1),at(start-1),finish(end),'desk.move');
            shift(-1);
        }else if(action==='moveDown'){
            if(end===last || (end+1===last&&!cm.getLine(last)))return;
            cm.replaceRange(cm.getLine(end+1)+'\n'+block,at(start),finish(end+1),'desk.move');
            shift(1);
        }else if(action==='itemize'||action==='enumerate'){
            const open='\\begin{'+action+'}', close='\\end{'+action+'}';
            const wrapped=start>0 && end<last && cm.getLine(start-1).trim()===open && cm.getLine(end+1).trim()===close;
            const lines=rows.map(line=>wrapped?line.replace(/^[ \t]*\\item(?:[ \t]|$)/,''):'  \\item '+line);
            const text=wrapped?lines.join('\n'):[open,...lines,close].join('\n');
            cm.replaceRange(text,at(start-Number(wrapped)),finish(end+Number(wrapped)),'desk.list');
            const first=start+(wrapped?-1:1);
            if(block)cm.setSelection(at(first),finish(first+lines.length-1));
            else cm.setCursor(finish(first));
        }else{
            const edits=prefixEdits(rows,action);
            const updated=rows.map((line,i)=>{
                const {pos,cut,add}=edits[i];
                return line.slice(0,pos)+add+line.slice(pos+cut);
            }).join('\n');
            if(block===updated)return;
            const adjust=p=>{
                const edit=edits[p.line-start];
                if(!edit || p.ch<edit.pos)return p;
                return at(p.line,Math.max(edit.pos,p.ch-edit.cut)+edit.add.length);
            };
            cm.replaceRange(updated,at(start),finish(end),'desk.'+action);
            select((from.line!==to.line || from.ch!==to.ch) && from.ch===0?from:adjust(from),adjust(to));
        }
    });
}

// Resolve diagnostics against project-relative paths. Never guess between equal basenames.
export function diagnostics(log,files){
    const issues=[],seen=new Set();
    for(const match of log.matchAll(/\b(error|warning):\s*([^\r\n]+?\.(?:tex|sty|cls|bib|bst)):(\d+):[ \t]*([^\r\n]*)/gi)){
        const file=match[2].trim().replaceAll('\\','/').replace(/^\.\//,'').toLowerCase();
        const exact=files.find(name=>name.toLowerCase()===file);
        const candidates=files.filter(name=>file.endsWith('/'+name.toLowerCase()) || name.toLowerCase().endsWith('/'+file));
        const name=exact||(candidates.length===1?candidates[0]:null);
        const line=Number(match[3])-1;
        const key=name+':'+line+':'+match[1];
        if(!name||line<0||seen.has(key))continue;
        seen.add(key);
        issues.push({name,line,error:match[1].toLowerCase()==='error',message:match[4]});
    }
    return issues.some(issue=>issue.error)?issues.filter(issue=>issue.error):issues;
}
