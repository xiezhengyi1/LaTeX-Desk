import { $markSchema, $remark } from "@milkdown/kit/utils";

const tags = { underline: "u", highlight: "mark" };
const markup = /^<(\/?)(u|mark)>$/i;
const types = { u: "underline", mark: "highlight" };

export function recognizeInlineFormats(node) {
  if (!node.children) return;
  const input = node.children;
  const stack = [];
  const pairs = new Map();
  input.forEach((child, index) => {
    if (child.type === "break") { stack.length = 0; return; }
    const match = child.type === "html" && markup.exec(child.value);
    if (!match) return;
    const type = types[match[2].toLowerCase()];
    if (!match[1]) stack.push({ type, index });
    else if (stack.at(-1)?.type === type) {
      const open = stack.pop();
      if (index > open.index + 1) pairs.set(open.index, { type, end: index });
    } else stack.length = 0;
  });

  function collect(from, to) {
    const result = [];
    for (let index = from; index < to; index++) {
      const child = input[index];
      const match = pairs.get(index);
      if (match && match.end < to) {
        result.push({ type: match.type, children: collect(index + 1, match.end),
          position: { start: child.position.start, end: input[match.end].position.end } });
        index = match.end;
      } else {
        recognizeInlineFormats(child);
        result.push(child);
      }
    }
    return result;
  }
  if (pairs.size) node.children = collect(0, input.length);
  else input.forEach(recognizeInlineFormats);
}

function inlineFormatRemark() {
  const data = this.data();
  const extensions = data.toMarkdownExtensions ?? (data.toMarkdownExtensions = []);
  extensions.push({
    handlers: Object.fromEntries(Object.entries(tags).map(([type, tag]) => [type, (node, _, state, info) => {
      const open = `<${tag}>`, close = `</${tag}>`;
      return open + state.containerPhrasing(node, { ...info, before: open, after: close }) + close;
    }]))
  });
  return recognizeInlineFormats;
}

const parser = $remark("deskInlineFormats", () => inlineFormatRemark);
const marks = Object.entries(tags).flatMap(([type, tag]) => $markSchema(type, () => ({
  parseDOM: [{ tag }],
  toDOM: () => [tag, 0],
  parseMarkdown: {
    match: node => node.type === type,
    runner(state, node, mark) {
      if (state.hasMark(mark)) { state.next(node.children); return; }
      state.openMark(mark);
      state.next(node.children);
      state.closeMark(mark);
    }
  },
  toMarkdown: {
    match: mark => mark.type.name === type,
    runner(state, mark) { state.withMark(mark, type); }
  }
})));

export const inlineFormats = [...marks, ...parser];
