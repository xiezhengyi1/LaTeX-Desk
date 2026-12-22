const fs = require('node:fs');
const path = require('node:path');
process.chdir(__dirname);
const ui = 'ui';
const copy = (src,dst) => fs.cpSync(src,dst,{recursive:true});
const read = file => fs.readFileSync(file,'utf8');
const put = (file,value) => fs.writeFileSync(path.join(ui,file),value);
const version = read('../Info.plist').match(/CFBundleShortVersionString<\/key>\s*<string>([^<]+)/)[1];
if (version !== require('./package.json').version) throw Error('Update Windows/package.json version');
fs.rmSync(ui,{recursive:true,force:true});
fs.mkdirSync(ui);
for (const file of ['index.html','desk.css','renderer.js','source-commands.mjs','pdf.js','bridge.js']) copy(file,ui+'/'+file);
copy('../Resources/AppIcon.png',ui+'/icon.png');
copy('../Resources/Markdown/vendor',ui+'/md/vendor');
copy('../Resources/Markdown/preview.css',ui+'/md/preview.css');
copy('../Resources/EditorToolbar',ui+'/toolbar');
const toolbar='<link rel="stylesheet" href="../toolbar/style.css"><script src="../toolbar/hints.js"></script><script src="../bridge.js"></script>';
put('md/index.html',read('../Resources/Markdown/index.html').replace('</title>','</title>'+toolbar));
fs.mkdirSync('ui/svg');
// Both platforms use the same editors and script order. Only adapt the host and modifier keys.
const names = read('../Sources/Drawing/SVGEditor.swift').match(/let names = (\[[^\]]+\])/)[1];
const js = JSON.parse(names).map(name=>read('../Resources/SVGEditor/'+name+'.js')).join('\n');
put('svg/editor.js','(()=>{"use strict";\n'+js.replace(/\b(e|event)\.metaKey\b/g,'($1.ctrlKey || $1.metaKey)').replaceAll('⌘','Ctrl+')+'\n})();');
put('svg/index.html',read('../Resources/SVGEditor/editor.html')
    .replace("default-src 'none';","default-src 'none'; script-src 'self';")
    .replace("style-src 'unsafe-inline'","style-src 'self' 'unsafe-inline'")
    .replace('</head>',toolbar+'<script defer src="editor.js"></script></head>').replaceAll('⌘','Ctrl+'));
for (const file of ['LICENSE','lib/codemirror.js','lib/codemirror.css','mode/stex/stex.js','mode/markdown/markdown.js','addon/dialog/dialog.css','addon/dialog/dialog.js','addon/search/searchcursor.js','addon/search/search.js']) {
    copy('node_modules/codemirror/'+file,'ui/cm/'+path.basename(file));
}
for (const file of ['LICENSE','build/pdf.min.mjs','build/pdf.worker.min.mjs','web/pdf_viewer.css','cmaps','standard_fonts','wasm','iccs']) {
    copy('node_modules/pdfjs-dist/'+file,'ui/pdf/'+path.basename(file));
}

if (process.argv.includes('--package')) {
    if (process.platform!=='win32' || process.arch!=='x64') throw Error('Requires Windows x64');
    const dest='out/LaTeX Desk';
    fs.rmSync('out',{recursive:true,force:true});
    copy(path.dirname(require('electron')),dest);
    fs.renameSync(dest+'/electron.exe',dest+'/LaTeX Desk.exe');
    fs.rmSync(dest+'/resources/default_app.asar',{force:true});
    for (const file of ['package.json','main.cjs','project.cjs','tex-resources.cjs','preload.cjs','ui']) copy(file,dest+'/resources/app/'+file);
    copy(path.join(process.env.ENGINE_DIR,'tectonic.exe'),dest+'/resources/tectonic.exe');
    if (process.env.TEX_CHECKSUM_FILE) copy(process.env.TEX_CHECKSUM_FILE,dest+'/resources/app/texlive-v33.sha256');
    copy('../ThirdParty/Tectonic-LICENSE',dest+'/Tectonic-LICENSE');
    copy('README.md',dest+'/README.md');
}
