import { Plugin, PluginKey } from "@milkdown/kit/prose/state";
import { $prose } from "@milkdown/kit/utils";

const key = new PluginKey("deskTableLayout");
const edgeTolerance = 5;
const minimumRow = 28;
const maximumSize = 4000;
const clamp = (value, min, max) => Math.round(Math.min(max, Math.max(min, value)));

function tablesIn(doc) {
  const tables = [];
  const occurrences = new Map();
  doc.descendants((node, pos) => {
    if (node.type.name !== "table") return;
    let hash = 2166136261;
    node.firstChild?.forEach(cell => {
      for (const char of cell.textContent + "\0") hash = Math.imul(hash ^ char.codePointAt(0), 16777619);
    });
    const count = occurrences.get(hash) || 0;
    occurrences.set(hash, count + 1);
    tables.push({ pos, id: `${hash >>> 0}-${count}`, node });
    return false;
  });
  return tables;
}

function applyLayout(table, layout, position) {
  const block = table.closest(".milkdown-table-block");
  const group = table.querySelector(":scope > colgroup[data-desk-widths]");
  const rowRules = block.querySelector(":scope > style[data-desk-heights]");
  block.style.setProperty("--desk-table-width", layout?.width > 0 ? `${layout.width}px` : "100%");
  if (layout?.columns?.length && layout.columns.length === table.rows[0]?.cells.length && layout.columns.every(n => n > 0)) {
    const widths = group || document.createElement("colgroup");
    const total = layout.columns.reduce((sum, width) => sum + width, 0);
    widths.dataset.deskWidths = "";
    widths.replaceChildren(...layout.columns.map(width => {
      const col = document.createElement("col");
      col.style.width = `${width * 100 / total}%`;
      return col;
    }));
    if (!group) table.prepend(widths);
  } else {
    group?.remove();
  }
  if (layout?.rows?.some(height => height > 0)) {
    const styles = rowRules || document.createElement("style");
    styles.dataset.deskHeights = "";
    block.dataset.deskPosition = String(position);
    styles.textContent = layout.rows.map((height, index) =>
      height > 0 ? `[data-desk-position="${position}"] table.children > tbody > tr:nth-child(${index + 1}) { height: ${height}px }` : ""
    ).join("\n");
    if (!rowRules) block.append(styles);
  } else {
    rowRules?.remove();
  }
}

function targetAt(event) {
  const handle = event.target.closest?.(".desk-table-size");
  if (handle) return { table: handle.parentElement.querySelector("table.children"), axis: "both" };
  const cell = event.target.closest?.("table.children :is(td,th)");
  if (!cell || event.target.closest("a, button, input")) return;
  const bounds = cell.getBoundingClientRect();
  const column = event.clientX - bounds.left < edgeTolerance ? cell.cellIndex - 1
    : bounds.right - event.clientX < edgeTolerance ? cell.cellIndex : -1;
  if (column >= 0) return { table: cell.closest("table"), axis: "column", index: column };
  const row = event.clientY - bounds.top < edgeTolerance ? cell.parentElement.rowIndex - 1
    : bounds.bottom - event.clientY < edgeTolerance ? cell.parentElement.rowIndex : -1;
  if (row >= 0) return { table: cell.closest("table"), axis: "row", index: row };
}

function measure(target, saved) {
  const { table } = target;
  return {
    ...target,
    layout: saved || {},
    width: table.getBoundingClientRect().width,
    columns: Array.from(table.rows[0].cells, cell => cell.getBoundingClientRect().width),
    rows: Array.from(table.rows, row => row.getBoundingClientRect().height)
  };
}

function sizeAt(drag, dx, dy) {
  const layout = { ...drag.layout };
  const { axis, index } = drag;
  if (axis === "both" || axis === "column" && index === drag.columns.length - 1) {
    if (dx) layout.width = clamp(drag.width + dx, Math.max(90, drag.columns.length * 28), maximumSize);
  } else if (axis === "column") {
    const pair = drag.columns[index] + drag.columns[index + 1];
    const min = Math.min(48, pair / 3);
    layout.columns = drag.columns.map(width => Math.round(width));
    layout.columns[index] = clamp(drag.columns[index] + dx, min, pair - min);
    layout.columns[index + 1] = Math.round(pair - layout.columns[index]);
  }
  if (axis === "both" && dy) {
    const height = drag.rows.reduce((total, row) => total + row, 0);
    const scale = (height + dy) / height;
    layout.rows = drag.rows.map(row => clamp(row * scale, minimumRow, maximumSize));
  } else if (axis === "row") {
    layout.rows = drag.rows.map((row, i) => i === index
      ? clamp(row + dy, minimumRow, maximumSize) : (layout.rows?.[i] || 0));
  }
  return layout;
}

export function tableLayout(initial, persist) {
  return $prose(() => new Plugin({
    key,
    state: {
      init: (_, state) => new Map(tablesIn(state.doc).flatMap(({ pos, id }) => initial[id] ? [[pos, initial[id]]] : [])),
      apply(transaction, previous) {
        const update = transaction.getMeta(key);
        if (update) {
          const next = new Map(previous);
          if (update.layout) next.set(update.pos, update.layout);
          else next.delete(update.pos);
          return next;
        }
        if (!transaction.docChanged || !previous.size) return previous;
        const moved = new Map(tablesIn(transaction.before).map(table => [table.pos, table.id]));
        const nextTables = tablesIn(transaction.doc);
        const next = new Map();
        for (const [pos, layout] of previous) {
          const mapped = transaction.mapping.mapResult(pos, 1);
          const resized = transaction.getMeta("deskTableResize") === pos;
          const table = (resized && nextTables.find(table => table.pos === pos))
            || (!mapped.deleted && nextTables.find(table => table.pos === mapped.pos))
            || nextTables.find(table => table.id === moved.get(pos));
          if (table && !next.has(table.pos)) {
            next.set(table.pos, {
              ...layout,
              columns: table.node.firstChild?.childCount === layout.columns?.length ? layout.columns : [],
              rows: table.node.childCount === layout.rows?.length ? layout.rows : []
            });
          }
        }
        return next;
      }
    },
    view(view) {
      const bound = new AbortController();
      const events = { capture: true, signal: bound.signal };
      let entries = new Map(), hovered, drag;
      let written = new Map(Object.entries(initial).map(([id, layout]) => [id, JSON.stringify(layout)]));
      function showCursor(target) {
        const next = target?.table.closest(".milkdown-table-block");
        if (next !== hovered) {
          if (hovered) delete hovered.dataset.deskResize;
          hovered = next;
        }
        if (next && next.dataset.deskResize !== target.axis) next.dataset.deskResize = target.axis;
      }
      function render(previous) {
        const layouts = key.getState(view.state);
        if (previous?.doc === view.state.doc && key.getState(previous) === layouts) return;
        entries = new Map();
        const current = new Map();
        for (const { pos, id } of tablesIn(view.state.doc)) {
          const block = view.nodeDOM(pos);
          if (!(block instanceof HTMLElement)) continue;
          const table = block.querySelector("table.children");
          if (!table) continue;
          entries.set(table, pos);
          if (!block.querySelector(":scope > .desk-table-size")) {
            const handle = document.createElement("button");
            handle.type = "button";
            handle.className = "desk-table-size";
            handle.contentEditable = "false";
            handle.title = "拖动调整表格宽高，双击恢复自动尺寸";
            handle.setAttribute("aria-label", handle.title);
            block.append(handle);
          }
          const layout = layouts.get(pos);
          applyLayout(table, layout, pos);
          if (layout) current.set(id, JSON.stringify(layout));
        }
        if (previous) {
          const updates = Object.fromEntries([...current].filter(([id, value]) => written.get(id) !== value)
            .map(([id, value]) => [id, JSON.parse(value)]));
          const removed = [...written.keys()].filter(id => !current.has(id));
          if (removed.length || Object.keys(updates).length) persist(updates, removed);
        }
        written = current;
      }
      function commit(pos, layout) {
        view.dispatch(view.state.tr.setMeta(key, { pos, layout }).setMeta("addToHistory", false));
      }
      view.dom.addEventListener("pointermove", event => {
        const target = drag || (view.editable && !event.buttons ? targetAt(event) : undefined);
        showCursor(target);
        if (!drag || event.pointerId !== drag.pointer) return;
        const dx = event.clientX - drag.x;
        const dy = event.clientY - drag.y;
        if (!drag.next && Math.max(Math.abs(dx), Math.abs(dy)) < 2) return;
        drag.next = sizeAt(drag, dx, dy);
        applyLayout(drag.table, drag.next, drag.pos);
      }, events);
      view.dom.addEventListener("pointerleave", () => { if (!drag) showCursor(); }, events);
      view.dom.addEventListener("pointerdown", event => {
        if (!view.editable || event.button !== 0 || drag) return;
        const target = targetAt(event);
        const pos = entries.get(target?.table);
        if (pos == null) return;
        event.preventDefault();
        event.stopPropagation();
        drag = { ...measure(target, key.getState(view.state).get(pos)), pos, pointer: event.pointerId, x: event.clientX, y: event.clientY };
        if (event.isTrusted) view.dom.setPointerCapture(event.pointerId);
        showCursor(drag);
      }, events);
      function finish(event) {
        if (!drag || event.pointerId !== drag.pointer) return;
        const { table, pos, next, layout } = drag;
        drag = undefined;
        showCursor();
        if (!entries.has(table)) return;
        if (event.type === "pointerup" && next) commit(pos, next);
        else if (next) applyLayout(table, layout, pos);
      }
      for (const event of ["pointerup", "pointercancel", "lostpointercapture"]) view.dom.addEventListener(event, finish, events);
      view.dom.addEventListener("dblclick", event => {
        if (!event.target.closest?.(".desk-table-size")) return;
        const pos = entries.get(targetAt(event)?.table);
        if (pos == null) return;
        event.preventDefault();
        commit(pos);
      }, events);
      view.dom.addEventListener("keydown", event => {
        if (!event.target.closest?.(".desk-table-size")) return;
        const target = targetAt(event);
        const pos = entries.get(target?.table);
        const arrow = { ArrowLeft: [-16, 0], ArrowRight: [16, 0], ArrowUp: [0, -16], ArrowDown: [0, 16] }[event.key];
        if (pos == null || (!arrow && event.key !== "Backspace")) return;
        event.preventDefault();
        event.stopPropagation();
        commit(pos, arrow ? sizeAt(measure(target, key.getState(view.state).get(pos)), ...arrow) : undefined);
      }, events);
      render();
      return { update: (_, previous) => render(previous), destroy: () => bound.abort() };
    }
  }));
}
