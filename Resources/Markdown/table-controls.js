import { commandsCtx } from "@milkdown/kit/core";
import { TableNodeView } from "@milkdown/kit/component/table-block";
import { createTable, insertTableCommand, tableSchema } from "@milkdown/kit/preset/gfm";
import { Selection } from "@milkdown/kit/prose/state";
import { deleteTable, TableMap } from "@milkdown/kit/prose/tables";
import { $prose, $view } from "@milkdown/kit/utils";
import { Plugin } from "@milkdown/kit/prose/state";

class SelectableTableView extends TableNodeView {
  update(node) {
    // Selection decorations change while dragging. Keep the cell DOM under the pointer.
    if (node.eq(this.node)) return true;
    return super.update(node);
  }

  stopEvent(event) {
    const target = event.target;
    if ((event.type === "pointerdown" || event.type === "mousedown") &&
        target instanceof Element && this.contentDOM.contains(target) &&
        target.closest("td,th") && !target.closest("button")) {
      // Let ProseMirror turn a drag across cell boundaries into a CellSelection.
      return false;
    }
    return super.stopEvent(event);
  }
}

export const selectableTableView = $view(tableSchema.node, ctx =>
  (node, view, getPos) => new SelectableTableView(ctx, node, view, getPos));

export function selectedTable(state) {
  const { selection } = state;
  const $cursor = selection.$anchorCell || selection.$from;
  let cellStart = selection.$anchorCell?.pos;
  for (let depth = $cursor.depth; depth > 0; depth--) {
    const node = $cursor.node(depth);
    const role = node.type.spec.tableRole;
    if (role === "cell" || role === "header_cell") cellStart = $cursor.before(depth);
    if (role !== "table") continue;
    const pos = $cursor.before(depth);
    const map = TableMap.get(node);
    const offset = cellStart - pos - 1;
    if (!map.map.includes(offset)) return;
    const first = map.findCell(offset);
    const rect = selection.$headCell ? map.rectBetween(offset, selection.$headCell.pos - pos - 1) : first;
    return { node, pos, map, first, rect, alignment: node.nodeAt(offset)?.attrs.alignment || "left" };
  }
}

function resizeTable(ctx, view, table, rows, columns) {
  if (rows === table.map.height && columns === table.map.width) return;
  const blank = createTable(ctx, rows, columns);
  const body = [];
  blank.forEach((row, _, r) => {
    const previous = table.node.maybeChild(r);
    const cells = [];
    row.forEach((cell, _, c) => {
      const existing = previous?.maybeChild(c);
      const alignment = table.node.firstChild?.maybeChild(c)?.attrs.alignment;
      cells.push(existing || cell.type.create({ ...cell.attrs, alignment }, cell.content));
    });
    body.push(row.type.create(row.attrs, cells));
  });
  const node = table.node.type.create(table.node.attrs, body);
  const tr = view.state.tr.replaceWith(table.pos, table.pos + table.node.nodeSize, node);
  tr.setMeta("deskTableResize", table.pos);
  const map = TableMap.get(node);
  const row = Math.min(table.first.top, rows - 1), col = Math.min(table.first.left, columns - 1);
  const cell = table.pos + 1 + map.positionAt(row, col, node);
  tr.setSelection(Selection.near(tr.doc.resolve(cell + 1)));
  view.dispatch(tr.scrollIntoView());
}

export function alignColumns(view, alignment) {
  const table = selectedTable(view.state);
  if (!table) return;
  const tr = view.state.tr;
  const cells = new Set();
  for (let row = 0; row < table.map.height; row++) {
    for (let col = table.rect.left; col < table.rect.right; col++) {
      cells.add(table.map.map[row * table.map.width + col]);
    }
  }
  for (const offset of cells) {
    const pos = table.pos + 1 + offset, cell = tr.doc.nodeAt(pos);
    if (cell.attrs.alignment !== alignment) tr.setNodeMarkup(pos, null, { ...cell.attrs, alignment });
  }
  if (tr.docChanged) view.dispatch(tr);
}

function element(tag, properties = {}) {
  return Object.assign(document.createElement(tag), properties);
}

export function chooseTableSize(ctx, view, table = selectedTable(view.state)) {
  if (document.querySelector(".desk-table-dialog")) return;
  const documentBefore = view.state.doc;
  const dialog = element("dialog", { className: "desk-table-dialog" });
  const form = element("form", { method: "dialog" });
  const title = element("b", { textContent: table ? "调整表格行列" : "插入表格" });
  const fields = element("div", { className: "desk-table-fields" });
  const input = (label, value, min, max) => {
    const field = element("label", { textContent: label });
    const control = element("input", { type: "number", required: true, min, max, value });
    field.append(control);
    fields.append(field);
    return control;
  };
  const columns = input("列", table?.map.width ?? 3, 1, Math.max(30, table?.map.width || 0));
  const rows = input("行", table?.map.height ?? 4, 2, Math.max(100, table?.map.height || 0));
  const actions = element("div", { className: "desk-table-actions" });
  const cancel = element("button", { type: "button", textContent: "取消" });
  cancel.onclick = () => dialog.close();
  actions.append(cancel, element("button", { textContent: "确定", type: "submit" }));
  form.append(title, fields, actions);
  form.onsubmit = event => {
    event.preventDefault();
    if (!view.state.doc.eq(documentBefore)) { dialog.close(); return; }
    if (table) resizeTable(ctx, view, table, rows.valueAsNumber, columns.valueAsNumber);
    else ctx.get(commandsCtx).call(insertTableCommand.key, { row: rows.valueAsNumber, col: columns.valueAsNumber });
    dialog.close();
  };
  dialog.onclose = () => { dialog.remove(); view.focus(); };
  dialog.append(form);
  document.body.append(dialog);
  dialog.showModal();
  columns.select();
}

const images = {
  grid: "M3 3h4v4H3zm7 0h4v4h-4zM3 10h4v4H3zm7 0h4v4h-4z",
  left: "M2 3h13M2 7h9M2 11h13M2 15h9",
  center: "M2 3h13M4 7h9M2 11h13M4 15h9",
  right: "M2 3h13M6 7h9M2 11h13M6 15h9",
  trash: "M2.5 4.5h12M6 4.5V2h5v2.5M4 5l1 10h7l1-10M7 7.5v5m3-5v5"
};

export const tableControls = $prose(ctx => new Plugin({
  view(view) {
    const bar = element("div", { className: "desk-table-toolbar", contentEditable: "false" });
    bar.setAttribute("aria-label", "表格工具");
    let grid, active;
    const controller = new AbortController();
    function closeGrid() { grid?.remove(); grid = null; }
    function tool(icon, label, run) {
      const button = element("button", { type: "button", title: label });
      button.innerHTML = `<svg viewBox="0 0 17 17" aria-hidden="true"><path d="${images[icon]}" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"/></svg>`;
      button.setAttribute("aria-label", label);
      button.addEventListener("mousedown", event => event.preventDefault());
      button.onclick = run;
      bar.append(button);
      return button;
    }

    function openGrid(anchor) {
      if (grid) { closeGrid(); return; }
      const table = active;
      if (!table) return;
      grid = element("div", { className: "desk-table-grid" });
      grid.addEventListener("mousedown", event => event.preventDefault());
      const cells = element("div", { className: "desk-table-grid-cells" });
      const count = element("output");
      const options = [];
      const show = (columns, rows) => {
        count.textContent = `${columns} 列 × ${rows} 行`;
        for (const [button, c, r] of options) button.classList.toggle("included", c <= columns && r <= rows);
      };
      for (let r = 1; r <= 10; r++) {
        for (let c = 1; c <= 8; c++) {
          const button = element("button", { type: "button" });
          button.disabled = r < 2;
          button.setAttribute("aria-label", `${c} 列 ${r} 行`);
          button.onpointerenter = () => show(c, Math.max(2, r));
          button.onfocus = () => show(c, r);
          button.onclick = () => {
            closeGrid();
            if (active?.node === table.node) resizeTable(ctx, view, table, r, c);
            view.focus();
          };
          options.push([button, c, r]);
          cells.append(button);
        }
      }
      const custom = element("button", { type: "button", textContent: "自定义行列…" });
      custom.onclick = () => { closeGrid(); chooseTableSize(ctx, view, table); };
      show(table.map.width, table.map.height);
      grid.append(cells, count, custom);
      document.body.append(grid);
      const { left, bottom } = anchor.getBoundingClientRect();
      grid.style.left = `${Math.max(4, Math.min(left, innerWidth - grid.offsetWidth - 4))}px`;
      grid.style.top = `${Math.max(4, Math.min(bottom + 4, innerHeight - grid.offsetHeight - 4))}px`;
    }
    const sizeButton = tool("grid", "调整表格行列", () => openGrid(sizeButton));
    const align = ["left", "center", "right"].map((id, index) =>
      [id, tool(id, ["左对齐", "居中对齐", "右对齐"][index], () => { alignColumns(view, id); view.focus(); })]);
    tool("trash", "删除表格", () => { deleteTable(view.state, view.dispatch); view.focus(); });

    const update = () => {
      const table = selectedTable(view.state);
      const nodeView = table && view.nodeDOM(table.pos);
      if (table?.node !== active?.node) closeGrid();
      active = table;
      if (!(nodeView instanceof HTMLElement)) { bar.remove(); return; }
      if (bar.parentNode !== nodeView) nodeView.append(bar);
      for (const [id, button] of align) button.setAttribute("aria-pressed", String(table.alignment === id));
    };
    document.addEventListener("pointerdown", event => {
      if (grid && !grid.contains(event.target) && !bar.contains(event.target)) closeGrid();
    }, { signal: controller.signal });
    document.addEventListener("keydown", event => {
      if (grid && event.key === "Escape") { closeGrid(); view.focus(); event.preventDefault(); event.stopPropagation(); }
    }, { capture: true, signal: controller.signal });
    window.addEventListener("scroll", closeGrid, { passive: true, signal: controller.signal });
    update();
    return { update, destroy() { controller.abort(); bar.remove(); closeGrid(); } };
  }
}));
