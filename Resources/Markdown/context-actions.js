import { commandsCtx, editorViewCtx, serializerCtx } from "@milkdown/kit/core";
import { addRowAfterCommand, addRowBeforeCommand } from "@milkdown/kit/preset/gfm";
import { isMarkActive } from "@milkdown/kit/prose";
import { toggleMark } from "@milkdown/kit/prose/commands";
import { Fragment, Slice } from "@milkdown/kit/prose/model";
import { Selection } from "@milkdown/kit/prose/state";
import { addColumnBefore, addColumnAfter, deleteColumn, deleteRow,
  deleteTable } from "@milkdown/kit/prose/tables";
import { alignColumns, chooseTableSize, selectedTable } from "./table-controls.js";

const inline = new Set(["underline", "highlight"]);
const tableCommands = {
  "row-delete": deleteRow,
  "column-before": addColumnBefore, "column-after": addColumnAfter, "column-delete": deleteColumn,
  "table-delete": deleteTable
};

function insertParagraph(view, above) {
  const { state } = view;
  const { $from, $to } = state.selection;
  const pos = above ? ($from.depth ? $from.before(1) : $from.pos)
    : ($to.depth ? $to.after(1) : $to.pos);
  const tr = state.tr.insert(pos, state.schema.nodes.paragraph.create());
  tr.setSelection(Selection.near(tr.doc.resolve(pos + 1)));
  view.dispatch(tr.scrollIntoView());
}

export function extraAction(ctx, id) {
  const view = ctx.get(editorViewCtx);
  const { state, dispatch } = view;
  if (inline.has(id)) return toggleMark(state.schema.marks[id])(state, dispatch);
  if (id === "clear-format") {
    const { from, to } = state.selection;
    view.dispatch(state.tr.removeMark(from, to).setStoredMarks([]));
  } else if (id === "paragraph-above" || id === "paragraph-below") {
    insertParagraph(view, id === "paragraph-above");
  } else if (id === "table") {
    chooseTableSize(ctx, view);
  } else if (id.startsWith("align-")) {
    alignColumns(view, id.slice(6));
  } else if (id === "row-before" || id === "row-after") {
    const table = selectedTable(state);
    if (!table || id === "row-before" && table.rect.top === 0) return false;
    const command = id === "row-before" ? addRowBeforeCommand : addRowAfterCommand;
    return ctx.get(commandsCtx).call(command.key);
  } else if (Object.hasOwn(tableCommands, id)) {
    const table = selectedTable(state);
    if (!table || id === "row-delete" && (table.rect.top === 0 || table.map.height - (table.rect.bottom - table.rect.top) < 2) ||
        id === "column-delete" && table.map.width - (table.rect.right - table.rect.left) < 1) return false;
    return tableCommands[id](state, dispatch);
  } else return false;
  return true;
}

export function selectionData(ctx, format) {
  const view = ctx.get(editorViewCtx);
  const { selection, doc, schema } = view.state;
  if (selection.empty) return null;
  const slice = selection.content();
  const plainText = slice.content.textBetween(0, slice.content.size, "\n", node =>
    node.attrs.alt || node.attrs.value || (node.type.name.includes("image") ? "图片" : ""));
  if (format === "plain") return { text: plainText };
  if (format === "markdown") {
    const document = schema.topNodeType.createAndFill(null, slice.content);
    return { text: document ? ctx.get(serializerCtx)(document) : view.serializeForClipboard(slice).text };
  }
  const { dom } = view.serializeForClipboard(slice);
  for (const child of dom.querySelectorAll("[data-pm-slice]")) child.removeAttribute("data-pm-slice");
  for (const child of dom.querySelectorAll("script,style")) child.remove();
  const html = dom.innerHTML;
  return format === "html" ? { text: html } : { text: plainText, html };
}

export function pasteContent(ctx, text, html, plain) {
  const view = ctx.get(editorViewCtx);
  view.focus();
  if (!plain) return (html && view.pasteHTML(html)) || (text && view.pasteText(text));
  if (!text) return false;
  const { state } = view;
  const lines = text.split(/\r\n?|\n/);
  if (lines.length === 1) view.dispatch(state.tr.insertText(text).scrollIntoView());
  else {
    const blocks = lines.map(line => state.schema.nodes.paragraph.create(null, line ? state.schema.text(line) : null));
    view.dispatch(state.tr.replaceSelection(new Slice(Fragment.fromArray(blocks), 1, 1)).scrollIntoView());
  }
  return true;
}

export function contextState(ctx, event, formats) {
  const view = ctx.get(editorViewCtx);
  const click = view.posAtCoords({ left: event.clientX, top: event.clientY });
  const { selection } = view.state;
  if (click && (selection.empty || click.pos < selection.from || click.pos > selection.to)) {
    const pos = view.state.doc.resolve(click.pos);
    view.dispatch(view.state.tr.setSelection(Selection.near(pos)));
  }
  view.focus();
  const state = view.state;
  const table = selectedTable(state);
  const $from = state.selection.$from;
  const level = $from.parent.type.name === "heading" ? $from.parent.attrs.level : 0;
  const marks = [...inline].filter(id => isMarkActive(state, state.schema.marks[id]));
  return {
    selected: !state.selection.empty,
    applied: [`heading-${level}`, ...marks, ...[...formats].filter(([, active]) => active(ctx)).map(([id]) => id)],
    table: table && {
      alignment: table.alignment, afterHeader: table.rect.top > 0,
      canDeleteRow: table.rect.top > 0 && table.map.height - (table.rect.bottom - table.rect.top) >= 2,
      canDeleteColumn: table.map.width - (table.rect.right - table.rect.left) >= 1
    }
  };
}
