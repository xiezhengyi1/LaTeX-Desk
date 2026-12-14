// Runs only in the two packaged editor frames. Project SVG is rendered in a script-free sandbox.
const send = {postMessage: message=>parent.editorMessage(window,message)};
window.webkit = {messageHandlers:{svgEditor:send,markdownEditor:send}};
document.addEventListener('keydown',e=>parent.deskKey(e),true);
document.addEventListener('DOMContentLoaded',()=>{
    const root=document.documentElement;
    root.style.setProperty('--tool-height','28px');
    root.style.setProperty('--tool-control-height','24px');
});
