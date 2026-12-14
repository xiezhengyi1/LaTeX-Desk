import { SchemaReady, editorViewOptionsCtx, nodeViewCtx } from "@milkdown/kit/core";
import { codeBlockView } from "@milkdown/kit/component/code-block";
import { Selection, TextSelection } from "@milkdown/kit/prose/state";
import katex from "katex";

export const mathOptions = { trust: false, maxExpand: 500, maxSize: 20, strict: "ignore" };
const inlineType = "math_inline";
const isFormulaBlock = node => node?.type.name === "code_block" && node.attrs.language?.toLowerCase() === "latex";
const formulaViews = new WeakMap();
let activeFormula;

function element(tag, className, text = "") {
  const result = document.createElement(tag);
  result.className = className;
  result.textContent = text;
  return result;
}

class FormulaView {
  constructor(node, view, getPos, display) {
    this.node = node;
    this.view = view;
    this.getPos = getPos;
    this.display = display;
    this.dom = element(display ? "div" : "span", `desk-math desk-math-${display ? "block" : "inline"}`);
    this.dom.contentEditable = "false";
    formulaViews.set(this.dom, this);
    this.preview = element("span", "desk-math-preview");
    this.preview.tabIndex = -1;
    this.preview.setAttribute("aria-label", display ? "编辑公式块" : "编辑行内公式");
    this.preview.addEventListener("mousedown", event => {
      if (event.button === 0 && !event.shiftKey && !event.metaKey) event.preventDefault();
    });
    this.preview.addEventListener("click", event => {
      if (!event.shiftKey && !event.metaKey) this.open();
    });
    this.dom.append(this.preview);
    this.render(this.value);
  }

  get value() { return this.display ? this.node.textContent : this.node.attrs.value; }

  render(value) {
    if (this.rendered === value) return;
    this.rendered = value;
    this.preview.classList.remove("desk-math-invalid");
    this.preview.removeAttribute("title");
    if (!value.trim()) {
      this.preview.textContent = this.display ? "空公式块" : "$…$";
      return;
    }
    try {
      katex.render(value, this.preview, { ...mathOptions, displayMode: this.display, throwOnError: true });
    } catch (error) {
      if (!(error instanceof katex.ParseError)) throw error;
      this.preview.textContent = this.input ? "公式暂时无法渲染" : value;
      this.preview.classList.add("desk-math-invalid");
      this.preview.title = error.message;
      return;
    }
  }

  open(edge = 1) {
    if (!this.view.editable) return;
    if (this.input) { this.input.focus({ preventScroll: true }); return; }
    activeFormula?.close();
    const field = element(this.display ? "textarea" : "input", "desk-math-input");
    const panel = element(this.display ? "div" : "span", "desk-math-source");
    const line = element("span", "desk-math-field");
    const mirror = element("span", "desk-math-mirror");
    mirror.setAttribute("aria-hidden", "true");
    field.setAttribute("aria-label", this.display ? "公式块 LaTeX 源码" : "行内公式 LaTeX 源码");
    field.spellcheck = false;
    field.setAttribute("autocapitalize", "off");
    field.setAttribute("autocomplete", "off");
    field.value = this.value;
    if (this.display) field.rows = 1;
    mirror.textContent = field.value + " ";
    line.append(mirror, field);
    const delimiter = this.display ? "$$" : "$";
    panel.append(element("span", "desk-math-delimiter", delimiter), line, element("span", "desk-math-delimiter", delimiter));
    if (this.display) {
      const done = element("button", "desk-math-done", "✓");
      done.type = "button";
      done.setAttribute("aria-label", "完成公式编辑");
      done.title = "完成公式编辑（⌘Return）";
      done.addEventListener("mousedown", event => event.preventDefault());
      done.addEventListener("click", () => this.close(1));
      panel.append(done);
    }
    field.addEventListener("input", event => {
      mirror.textContent = field.value + " ";
      if (!event.isComposing) this.write(field.value);
      else this.render(field.value);
    });
    field.addEventListener("compositionend", () => this.write(field.value));
    field.addEventListener("keydown", event => this.onKeyDown(event));
    panel.addEventListener("focusout", event => {
      if (!panel.contains(event.relatedTarget)) this.close();
    });
    this.input = field;
    this.mirror = mirror;
    this.panel = panel;
    activeFormula = this;
    this.dom.classList.add("desk-math-editing");
    this.dom.prepend(panel);
    this.rendered = undefined;
    this.render(field.value);
    field.focus({ preventScroll: true });
    const offset = edge < 0 ? 0 : field.value.length;
    field.setSelectionRange(offset, offset);
    panel.scrollIntoView({ block: "nearest" });
    this.notify(true);
  }

  notify(editing) {
    this.view.dom.dispatchEvent(new CustomEvent("desk-math-focus", { bubbles: true, detail: editing }));
  }

  write(value) {
    const pos = this.getPos();
    if (pos == null || value === this.value) return;
    const { state } = this.view;
    const tr = state.tr;
    if (this.display) {
      tr.insertText(value, pos + 1, pos + this.node.nodeSize - 1);
    } else {
      tr.setNodeMarkup(pos, null, { value }, this.node.marks);
    }
    this.view.dispatch(tr);
  }

  update(node) {
    if (node.type !== this.node.type || this.display && !isFormulaBlock(node)) return false;
    this.node = node;
    if (this.input && this.input.value !== this.value) {
      this.input.value = this.value;
      this.mirror.textContent = this.value + " ";
    }
    this.render(this.value);
    return true;
  }

  close(direction = 0) {
    if (!this.input) return;
    this.write(this.input.value);
    const panel = this.panel;
    this.input = this.mirror = this.panel = null;
    activeFormula = null;
    this.dom.classList.remove("desk-math-editing");
    panel.remove();
    this.rendered = undefined;
    this.render(this.value);
    this.notify(false);
    const pos = this.getPos();
    if (!direction || pos == null) return;

    const { state } = this.view;
    const tr = state.tr;
    let boundary = direction < 0 ? pos : pos + this.node.nodeSize;
    if (this.display) {
      const $boundary = tr.doc.resolve(boundary);
      const adjacent = direction < 0 ? $boundary.nodeBefore : $boundary.nodeAfter;
      if (!adjacent?.isTextblock || adjacent.type.spec.code) {
        const paragraph = state.schema.nodes.paragraph;
        if ($boundary.parent.canReplaceWith($boundary.index(), $boundary.index(), paragraph)) {
          tr.insert(boundary, paragraph.create());
          boundary++;
        }
      }
    }
    const selection = this.display ? Selection.near(tr.doc.resolve(boundary), direction)
      : TextSelection.create(tr.doc, boundary);
    this.view.dispatch(tr.setSelection(selection).scrollIntoView());
    this.view.focus();
  }

  onKeyDown(event) {
    if (event.isComposing) return;
    const { key } = event;
    const { selectionStart: start, selectionEnd: end, value } = this.input;
    let direction;
    if (key === "Escape" || key === "Enter" && (!this.display || event.metaKey)) {
      direction = 1;
    } else if (key === "Tab") {
      direction = event.shiftKey ? -1 : 1;
    } else if (!event.shiftKey && !event.metaKey && !event.altKey && !event.ctrlKey && start === end) {
      if (key === "ArrowLeft" && start === 0 || this.display && key === "ArrowUp" && !value.slice(0, start).includes("\n")) direction = -1;
      if (key === "ArrowRight" && end === value.length || this.display && key === "ArrowDown" && !value.slice(end).includes("\n")) direction = 1;
    }
    if (!direction) return;
    event.preventDefault();
    event.stopPropagation();
    this.close(direction);
  }

  setSelection(anchor, head) {
    if (!this.display || !this.view.hasFocus()) return;
    this.open();
    this.input?.setSelectionRange(Math.min(anchor, head), Math.max(anchor, head), anchor > head ? "backward" : "forward");
  }

  ignoreMutation() { return true; }
  stopEvent(event) { return Boolean(event.target.closest?.(".desk-math-source")); }

  destroy() {
    if (activeFormula !== this) return;
    activeFormula = null;
    this.input = this.mirror = this.panel = null;
    this.notify(false);
  }
}

function openAt(view, pos, edge) {
  const formula = formulaViews.get(view.nodeDOM(pos));
  formula?.open(edge);
  return Boolean(formula);
}

export function insertFormula(view, display, replaceDelimiter = false) {
  const { state } = view;
  const { selection } = state;
  const selectedNode = selection.node;
  if (display ? isFormulaBlock(selectedNode) : selectedNode?.type.name === inlineType) {
    return openAt(view, selection.from);
  }
  if (display && isFormulaBlock(selection.$from.parent)) {
    return openAt(view, selection.$from.before());
  }

  const tr = state.tr;
  const text = state.doc.textBetween(selection.from, selection.to, "\n");
  let pos;
  if (display) {
    const { $from, $to } = selection;
    const type = state.schema.nodes.code_block;
    const content = text ? state.schema.text(text) : null;
    const node = type.create({ language: "LaTeX" }, content);
    if (replaceDelimiter || selection.empty && $from.parent.type.name === "paragraph" && !$from.parent.content.size) {
      pos = $from.before();
      tr.replaceWith(pos, $from.after(), node);
    } else if (selection.empty && $to.depth) {
      const $after = state.doc.resolve($to.after());
      if ($after.parent.canReplaceWith($after.index(), $after.index(), type)) {
        pos = $after.pos;
        tr.insert(pos, node);
      }
    }
    if (pos == null) {
      tr.replaceSelectionWith(node, false);
      const insertedEnd = tr.mapping.maps.at(-1);
      insertedEnd?.forEach((_, __, start, end) => {
        tr.doc.nodesBetween(start, end, (item, offset) => {
          if (item !== node) return pos == null;
          pos = offset;
          return false;
        });
      });
    }
  } else {
    const { $from, $to } = selection;
    if (!$from.sameParent($to) || !$from.parent.inlineContent || $from.parent.type.spec.code) return false;
    const node = state.schema.nodes[inlineType].create({ value: text.replace(/\s*\n\s*/g, " ") });
    pos = selection.from;
    tr.replaceSelectionWith(node);
  }
  if (pos == null || !tr.docChanged) return false;
  const target = tr.doc.nodeAt(pos);
  const boundary = pos + target.nodeSize;
  tr.setSelection(display ? Selection.near(tr.doc.resolve(boundary), 1) : TextSelection.create(tr.doc, boundary));
  view.dispatch(tr);
  return openAt(view, pos);
}

export function finishFormula() {
  if (!activeFormula) return false;
  activeFormula.close(1);
  return true;
}

export function clearFormulaFocus() { activeFormula?.close(); }

function handleMathKey(view, event) {
  if (event.isComposing || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return false;
  const { selection } = view.state;
  const { $from } = selection;
  if (event.key === "Enter" && selection.empty && $from.parent.type.name === "paragraph" &&
      $from.parent.textContent.trim() === "$$" && $from.parentOffset === $from.parent.content.size) {
    return insertFormula(view, true, true);
  }
  if (event.key === "Enter" || event.key === "Escape") {
    if (isFormulaBlock(selection.node) || selection.node?.type.name === inlineType) return openAt(view, selection.from);
    if (event.key === "Escape" && selection.empty) {
      if ($from.nodeBefore?.type.name === inlineType) return openAt(view, $from.pos - $from.nodeBefore.nodeSize);
      if ($from.nodeAfter?.type.name === inlineType) return openAt(view, $from.pos, -1);
    }
  }
  return false;
}

// Keep Milkdown's Markdown parser, serializer and ordinary code block view.
export function formulaEditing(ctx) {
  const createCodeView = codeBlockView(ctx);
  return async () => {
    await ctx.wait(SchemaReady);
    const cleanup = await createCodeView();
    ctx.update(nodeViewCtx, views => [
      ...views.map(([key, create]) => key === "code_block"
        ? [key, (node, view, getPos, ...decorations) => isFormulaBlock(node)
          ? new FormulaView(node, view, getPos, true)
          : create(node, view, getPos, ...decorations)]
        : [key, create]),
      [inlineType, (node, view, getPos) => new FormulaView(node, view, getPos, false)]
    ]);
    ctx.update(editorViewOptionsCtx, options => ({ ...options, handleKeyDown: handleMathKey }));
    return () => {
      cleanup();
      ctx.update(nodeViewCtx, views => views.filter(([key]) => key !== inlineType));
    };
  };
}
