// Runs only in the two packaged editor frames. Project SVG is rendered in a script-free sandbox.
const send = {postMessage: message=>parent.editorMessage(window,message)};
window.webkit = {messageHandlers:{svgEditor:send,markdownEditor:send}};
document.addEventListener('keydown',e=>parent.deskKey(e),true);
