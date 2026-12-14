import { CrepeBuilder } from "@milkdown/crepe/builder";
import { blockEdit } from "@milkdown/crepe/feature/block-edit";
import { codeMirror, setCodeMirrorTheme } from "@milkdown/crepe/feature/code-mirror";
import { cursor } from "@milkdown/crepe/feature/cursor";
import { imageBlock } from "@milkdown/crepe/feature/image-block";
import { latex } from "@milkdown/crepe/feature/latex";
import { codeBlockView } from "@milkdown/kit/component/code-block";
import { linkTooltip } from "@milkdown/crepe/feature/link-tooltip";
import { listItem } from "@milkdown/crepe/feature/list-item";
import { placeholder } from "@milkdown/crepe/feature/placeholder";
import { table } from "@milkdown/crepe/feature/table";
import { toolbar } from "@milkdown/crepe/feature/toolbar";
import { topBar } from "@milkdown/crepe/feature/top-bar";
import { editorViewCtx, remarkCtx } from "@milkdown/kit/core";
import { tableBlockView } from "@milkdown/kit/component/table-block";
import { listenerConfigCtx } from "@milkdown/kit/plugin/listener";
import { oneDark } from "@codemirror/theme-one-dark";
import "@milkdown/crepe/theme/common/style.css";
import { tableLayout } from "./table-layout.js";
import shortcuts from "./shortcuts.json";
import { remark } from "remark";
import remarkGfm from "remark-gfm";
import remarkMath from "remark-math";
import { markdownImages, markdownPDFPages, markdownWord } from "./export.js";
import { inlineFormats, recognizeInlineFormats } from "./inline-formats.js";
import { selectableTableView, tableControls } from "./table-controls.js";
import { contextState, extraAction, pasteContent, selectionData } from "./context-actions.js";
import { clearFormulaFocus, finishFormula, formulaEditing, insertFormula, mathOptions } from "./math-editor.js";

const exportParser = remark().use(remarkGfm).use(remarkMath);
function exportTree(text) {
  const tree = exportParser.parse(text);
  recognizeInlineFormats(tree);
  return tree;
}
window.markdownExportImages = text => markdownImages(exportTree(text));
window.markdownExportPDF = (text, assets, pageHeight) => markdownPDFPages(exportTree(text), assets, pageHeight);
window.markdownExportWord = (text, assets) => markdownWord(exportTree(text), assets);

const paper = document.getElementById("document");
const send = data => window.webkit?.messageHandlers.markdownEditor?.postMessage(data);
const localReference = value => value && !/^(?:[a-z][a-z\d+.-]*:|[/\\]|#)/i.test(value);
const safeDataImage = /^data:image\/(?:png|jpeg|gif|webp|avif|bmp);base64,/i;
let editor, creating;
let buffer, revision = 0, darkMode;
let mode = "rich", richScroll = 0;
const allShortcuts = [...shortcuts.styles, ...shortcuts.formats, ...shortcuts.context, ...shortcuts.modes, ...shortcuts.aliases];
const toolbarActions = new Map();
const activeFormats = new Map();
const formatToggles = new Set(["bold", "italic", "strikethrough", "code", "bullet-list", "ordered-list", "task-list",
  "link", "code-block", "quote"]);

function annotate(button, action) {
  button.dataset.hint = action.label;
  button.dataset.chord = (action.control ? "⌃" : "") + (action.option ? "⌥" : "")
    + (action.shift ? "⇧" : "") + "⌘" + action.key.toUpperCase();
  const modifiers = [...(action.control ? ["Control"] : []), ...(action.option ? ["Alt"] : []),
    ...(action.shift ? ["Shift"] : []), "Meta"];
  button.setAttribute("aria-keyshortcuts", [...modifiers, action.key.toUpperCase()].join("+"));
  button.setAttribute("aria-label", action.label);
}

function bindToolbar(builder) {
  const blocks = builder.getGroup("block").group;
  blocks.items = blocks.items.filter(item => item.key !== "math");
  const formatting = builder.getGroup("formatting");
  formatting.addItem("math-inline", {
    icon: '<svg viewBox="0 0 24 24"><path d="M11 4H8L5 20h3l3-16Zm-6 6h8v2H5Zm9 3 2 3-3 4h2l2-3 2 3h2l-3-4 3-3h-2l-2 2-1-2Z"/></svg>',
    active: () => false,
    onRun: ctx => insertFormula(ctx.get(editorViewCtx), false)
  });
  formatting.addItem("math", {
    icon: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M18 4H6l7 8-7 8h12"/></svg>',
    active: () => false,
    onRun: ctx => insertFormula(ctx.get(editorViewCtx), true)
  });
  for (const group of builder.build()) {
    for (const item of group.items) {
      if (item.key === "table") item.onRun = ctx => extraAction(ctx, "table");
      if (item.onRun) toolbarActions.set(item.key, item.onRun);
      if (formatToggles.has(item.key)) activeFormats.set(item.key, item.active);
      if (item.selector && item.key === "heading-selector") {
        item.selector.options.forEach(({ onSelect }, index) => toolbarActions.set(`heading-${index}`, onSelect));
      }
    }
  }
}

function bindSelectionToolbar(builder) {
  for (const group of builder.build()) {
    for (const item of group.items) {
      if (item.key !== "latex") continue;
      item.onRun = ctx => insertFormula(ctx.get(editorViewCtx), false);
      const action = shortcuts.formats.find(item => item.id === "math-inline");
      item.shortcut = "⌃⌘" + action.key.toUpperCase();
      item.ariaKeyshortcuts = "Control+Meta+" + action.key.toUpperCase();
    }
  }
}

function installModes() {
  const bar = paper.querySelector(".milkdown-top-bar");
  bar.classList.add("desk-editor-toolbar");
  const modes = document.createElement("nav");
  modes.className = "desk-markdown-modes desk-tool-segments";
  modes.setAttribute("aria-label", "Markdown 显示方式");
  for (const action of shortcuts.modes) {
    const button = document.createElement("button");
    button.type = "button";
    button.className = "desk-tool-button";
    button.dataset.mode = action.id;
    button.textContent = action.label;
    annotate(button, action);
    button.addEventListener("click", () => send({ kind: "mode", mode: action.id }));
    modes.append(button);
  }
  bar.prepend(modes);
  const toggles = new Set();
  function updatePressed(button) {
    button.setAttribute("aria-pressed", String(button.classList.contains("active")));
  }
  for (const [index, button] of bar.querySelectorAll(".top-bar-item").entries()) {
    const action = shortcuts.formats[index];
    if (!action) continue;
    annotate(button, action);
    if (formatToggles.has(action.id)) {
      toggles.add(button);
      updatePressed(button);
    }
  }
  new MutationObserver(records => {
    for (const { target } of records) {
      if (toggles.has(target)) updatePressed(target);
    }
  }).observe(bar, { attributes: true, subtree: true, attributeFilter: ["class"] });
  const selector = bar.querySelector(".top-bar-heading-selector");
  const selectorButton = selector.querySelector(".top-bar-heading-button");
  const selectorLabel = selector.querySelector(".top-bar-heading-label");
  selectorButton.dataset.hint = "标题级别";
  selectorButton.dataset.chord = "⌘1–⌘6";
  selectorButton.setAttribute("aria-label", "标题级别");
  function updateHeading() {
    selectorButton.dataset.heading = String(selectorLabel.textContent !== shortcuts.styles[0].label);
    for (const [index, option] of selector.querySelectorAll(".top-bar-heading-option").entries()) {
      if (shortcuts.styles[index]) annotate(option, shortcuts.styles[index]);
    }
  }
  updateHeading();
  new MutationObserver(updateHeading).observe(selector, { childList: true, characterData: true, subtree: true });
  globalThis.installDeskToolbarHints?.(bar);
  updateModeButtons();
}

window.runMarkdownFormat = function (action) {
  const run = toolbarActions.get(action);
  if (!editor || mode === "source" || document.activeElement?.closest("input, textarea, select, .cm-editor")) return false;
  return editor.editor.action(ctx => {
    const view = ctx.get(editorViewCtx);
    if (!view.editable || view.composing) return false;
    view.focus();
    if (!run) return extraAction(ctx, action);
    run(ctx);
    return true;
  });
};
window.finishMarkdownFormula = finishFormula;
paper.addEventListener("desk-math-focus", event => send({ kind: "math-focus", active: event.detail }));

let pendingCut;
window.copyMarkdownSelection = (format, cutting) => editor?.editor.action(ctx => {
  const { state } = ctx.get(editorViewCtx);
  pendingCut = cutting ? { doc: state.doc, selection: state.selection } : undefined;
  return selectionData(ctx, format);
});
window.pasteMarkdownContent = (text, html, plain) => editor?.editor.action(ctx => pasteContent(ctx, text, html, plain));
window.deleteMarkdownSelection = () => editor?.editor.action(ctx => {
  const view = ctx.get(editorViewCtx);
  if (pendingCut?.doc === view.state.doc && pendingCut.selection.eq(view.state.selection)) {
    view.dispatch(view.state.tr.deleteSelection().scrollIntoView());
  }
  pendingCut = undefined;
  view.focus();
});

paper.addEventListener("contextmenu", event => {
  if (!editor || mode === "source" || event.shiftKey ||
      !event.target.closest(".ProseMirror") || event.target.closest("button, input, textarea, select, .cm-editor")) return;
  const state = editor.editor.action(ctx => contextState(ctx, event, activeFormats));
  event.preventDefault();
  send({ kind: "context", x: event.clientX, y: event.clientY, ...state });
});

document.addEventListener("keydown", event => {
  if (event.defaultPrevented || event.isComposing || !event.metaKey) return;
  const action = allShortcuts.find(shortcut => shortcut.key === event.key.toLowerCase() &&
    Boolean(shortcut.control) === event.ctrlKey && Boolean(shortcut.option) === event.altKey &&
    Boolean(shortcut.shift) === event.shiftKey);
  if (!action) return;
  if (shortcuts.modes.includes(action)) send({ kind: "mode", mode: action.id });
  else if (!window.runMarkdownFormat(action.id)) return;
  event.preventDefault();
  event.stopPropagation();
}, true);

function updateModeButtons() {
  for (const button of paper.querySelectorAll(".desk-markdown-modes > button")) {
    button.setAttribute("aria-pressed", String(button.dataset.mode === mode));
  }
}

window.updateMarkdownLayout = function (nextMode, sourceInset, width = 890) {
  if (nextMode === "source" && mode !== "source") richScroll = window.scrollY;
  if (nextMode === "source") clearFormulaFocus();
  const restoreScroll = mode === "source" && nextMode !== "source";
  mode = nextMode;
  paper.dataset.mode = mode;
  paper.style.setProperty("--desk-source-inset", `${sourceInset}px`);
  paper.style.setProperty("--desk-md-width", width > 0 ? `${width}px` : "100vw");
  updateModeButtons();
  if (restoreScroll) window.scrollTo(0, richScroll);
};

window.revealMarkdownHeading = function (line) {
  if (!editor || mode === "source") return;
  const tree = editor.editor.action(ctx => ctx.get(remarkCtx).parse(buffer));
  const headings = [];
  function collect(node) {
    if (node.type === "heading") headings.push(node.position.start.line);
    else node.children?.forEach(collect);
  }
  collect(tree);
  const index = headings.indexOf(line);
  if (index >= 0) {
    paper.querySelectorAll(".ProseMirror :is(h1,h2,h3,h4,h5,h6)")[index]?.scrollIntoView({ block: "start" });
  }
};

function imageURL(source) {
  if (localReference(source)) return `desk-markdown-asset://project/?path=${encodeURIComponent(source)}`;
  if (safeDataImage.test(source) && source.length < 7_100_000) return source;
  return "";
}

function embedImage(file) {
  const mime = file.type.toLowerCase();
  if (!/^image\/(png|jpeg|gif|webp|avif|bmp)$/.test(mime) || file.size > 5 * 1024 * 1024) {
    send({ kind: "error", message: "图片上传支持 5 MB 以内的 PNG、JPEG、GIF、WebP、AVIF 或 BMP。项目中的其他图片可以通过相对路径引用。" });
    return Promise.resolve("");
  }
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(reader.result);
    reader.onerror = reject;
    reader.readAsDataURL(file);
  });
}

function slug(text) {
  return text.trim().toLowerCase().replace(/[^\p{L}\p{N}\p{M}_ -]/gu, "").replace(/ +/g, "-") || "section";
}

paper.addEventListener("click", event => {
  const target = event.target.closest("a[href]");
  if (!target || !(event.metaKey || event.ctrlKey || target.target === "_blank")) return;
  const href = target.getAttribute("href");
  if (!href) return;
  event.preventDefault();
  event.stopPropagation();
  if (href.startsWith("#")) {
    let label = href.slice(1);
    try { label = decodeURIComponent(label); } catch { /* Use the literal fragment. */ }
    if (!label) { window.scrollTo(0, 0); return; }
    const occurrences = new Map();
    for (const heading of paper.querySelectorAll(".ProseMirror :is(h1,h2,h3,h4,h5,h6)")) {
      const id = slug(heading.textContent);
      const count = occurrences.get(id) || 0;
      occurrences.set(id, count + 1);
      if (label === (count ? `${id}-${count}` : id)) {
        heading.scrollIntoView({ block: "start" });
        break;
      }
    }
  } else if (localReference(href) || /^(https?:\/\/|mailto:)/i.test(href)) {
    send({ kind: "link", href });
  }
}, true);

async function createEditor(text, tables) {
  const rich = new CrepeBuilder({ root: paper, defaultValue: text, preserveSource: true })
    .addFeature(codeMirror, { copyText: "复制代码" })
    .addFeature(cursor)
    .addFeature(listItem)
    .addFeature(blockEdit)
    .addFeature(linkTooltip)
    .addFeature(imageBlock, {
      proxyDomURL: imageURL, onUpload: embedImage,
      inlineUploadButton: "添加图片", inlineUploadPlaceholderText: "输入图片路径",
      blockUploadButton: "添加图片", blockUploadPlaceholderText: "输入图片路径",
      blockCaptionPlaceholderText: "图片说明", blockConfirmButton: "确定"
    })
    .addFeature(placeholder, { text: "开始写作。输入 / 插入内容。", mode: "doc" })
    .addFeature(toolbar, { latexLabel: "行内公式", buildToolbar: bindSelectionToolbar })
    .addFeature(table)
    .addFeature(latex, { katexOptions: mathOptions })
    .addFeature(topBar, {
      headingOptions: shortcuts.styles.map(({ label }, level) => ({ label, level: level || null })),
      buildTopBar: bindToolbar
    });
  rich.editor.config(ctx => {
    ctx.set(listenerConfigCtx, { debounce: 0 });
    // The formula node view owns its input, including when the node is selected.
    ctx.set("INLINE_LATEX_TOOLTIP_SPEC", {});
  });
  await rich.editor.remove(tableBlockView);
  await rich.editor.remove(codeBlockView);
  rich.editor.use(selectableTableView).use(inlineFormats).use(tableControls).use(formulaEditing);
  rich.editor.use(tableLayout(tables, (updates, removed) => send({ kind: "table-layout", updates, removed })));
  rich.on(listener => {
    listener.markdownUpdated((_, text, previous, info) => {
      if (text === buffer || info?.origins?.includes("workspace")) return;
      buffer = text;
      send({ kind: "edit", revision, text });
    });
    listener.focus(() => send({ kind: "focus" }));
  });
  await rich.create();
  installModes();
  return rich;
}

window.updateMarkdown = async function (text, dark, scale, version, tables = {}) {
  document.documentElement.dataset.theme = dark ? "dark" : "light";
  document.documentElement.style.setProperty("--desk-font-size", `${15 * scale}px`);
  document.documentElement.style.setProperty("--editor-scale", scale);
  try {
    if (!creating) {
      buffer = text;
      revision = version;
      creating = createEditor(text, tables);
    }
    editor = await creating;
    if (version < revision) return;
    revision = version;
    if (text !== buffer) {
      buffer = text;
      editor.setMarkdown(text, { addToHistory: false, origin: "workspace" });
    }
    if (darkMode !== dark) {
      darkMode = dark;
      editor.editor.action(setCodeMirrorTheme(dark ? oneDark : []));
    }
  } catch {
    send({ kind: "error", message: "无法打开富文本视图。可切换到源码继续编辑。" });
    throw new Error("Could not initialize Markdown editor");
  }
};

window.markdownSnapshot = function () {
  return editor ? { revision, text: editor.getMarkdown() } : null;
};
