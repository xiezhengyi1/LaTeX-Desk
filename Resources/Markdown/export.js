import { toHast } from "mdast-util-to-hast";
import { toHtml } from "hast-util-to-html";
import katex from "katex";
import {
  AlignmentType, BorderStyle, Document, ExternalHyperlink, HeadingLevel, ImageRun,
  LevelFormat, Packer, Paragraph, Table, TableCell, TableRow, TextRun, WidthType
} from "docx";

const fonts = { ascii: "Times New Roman", hAnsi: "Times New Roman", eastAsia: "PingFang SC" };
const headings = [HeadingLevel.HEADING_1, HeadingLevel.HEADING_2, HeadingLevel.HEADING_3,
  HeadingLevel.HEADING_4, HeadingLevel.HEADING_5, HeadingLevel.HEADING_6];
const safeHref = value => /^(?:https?:\/\/|mailto:|#)/i.test(value || "");
const textNode = value => ({ type: "text", value });
const childrenOf = node => node.children || [];
const plain = node => node.type === "text" ? node.value : childrenOf(node).map(plain).join("");
const imageData = /^data:image\/(png|jpeg|gif|webp|avif|bmp);base64,/i;
const isLocal = value => value && !/^(?:[a-z][a-z\d+.-]*:|[/\\]|#)/i.test(value);

function exportTree(tree) {
  return toHast(tree, {
    handlers: {
      html: (_, node) => textNode(node.value),
      underline: (state, node) => ({ type: "element", tagName: "u", properties: {}, children: state.all(node) }),
      highlight: (state, node) => ({ type: "element", tagName: "mark", properties: {}, children: state.all(node) }),
      inlineMath: (_, node) => ({ type: "element", tagName: "span", properties: { dataDeskMath: node.value }, children: [] }),
      math: (_, node) => ({ type: "element", tagName: "div", properties: { dataDeskMath: node.value }, children: [] }),
      code: (state, node) => {
        if (node.lang?.toLowerCase() === "latex") {
          return { type: "element", tagName: "div", properties: { dataDeskMath: node.value }, children: [] };
        }
        const code = { type: "element", tagName: "code", properties: {}, children: [textNode(node.value)] };
        state.patch(node, code);
        return { type: "element", tagName: "pre", properties: {}, children: [code] };
      }
    }
  });
}

function walk(node, visit) {
  visit(node);
  for (const child of childrenOf(node)) walk(child, visit);
}

export function markdownImages(tree) {
  const files = new Set();
  walk(exportTree(tree), node => {
    if (node.tagName === "img" && isLocal(node.properties.src)) files.add(node.properties.src);
  });
  return [...files];
}

function prepare(tree, assets) {
  const html = exportTree(tree);
  walk(html, node => {
    if (node.tagName === "a" && !safeHref(node.properties.href)) delete node.properties.href;
    if (node.tagName !== "img") return;
    const source = node.properties.src || "";
    const image = (Object.hasOwn(assets, source) && assets[source]) || (imageData.test(source) && source.length < 7_100_000 && source);
    if (image) node.properties.src = image;
    else Object.assign(node, { type: "text", value: node.properties.alt || "（图片）" });
  });
  return html;
}

export async function markdownPDFPages(tree, assets, pageHeight) {
  const html = prepare(tree, assets);
  walk(html, node => {
    const latex = node.properties?.dataDeskMath;
    if (latex == null) return;
    const formula = katex.renderToString(latex, {
      displayMode: node.tagName === "div", throwOnError: false, trust: false, maxExpand: 500, maxSize: 20
    });
    node.properties = {};
    node.children = [{ type: "raw", value: formula }];
  });
  document.body.className = "desk-markdown-export";
  const page = document.createElement("main");
  page.innerHTML = toHtml(html, { allowDangerousHtml: true });
  document.body.replaceChildren(page);
  await Promise.all([...page.querySelectorAll("img")].map(image => image.decode().catch(() => {})));
  await document.fonts.ready;

  const lines = [];
  const addRect = rect => {
    if (rect.height > 0 && rect.height < pageHeight * .9) lines.push([rect.top, rect.bottom]);
  };
  for (const block of page.querySelectorAll("img, tr, .katex-display")) addRect(block.getBoundingClientRect());
  for (const heading of page.querySelectorAll("h1,h2,h3,h4,h5,h6")) {
    const { top, height } = heading.getBoundingClientRect();
    const next = heading.nextElementSibling?.getBoundingClientRect();
    if (next) addRect({ top, bottom: next.top + Math.min(next.height, 20), height: next.top + Math.min(next.height, 20) - top });
    else if (height) addRect(heading.getBoundingClientRect());
  }
  const texts = document.createTreeWalker(page, NodeFilter.SHOW_TEXT);
  const range = document.createRange();
  while (texts.nextNode()) {
    if (!texts.currentNode.textContent.trim()) continue;
    range.selectNodeContents(texts.currentNode);
    for (const rect of range.getClientRects()) addRect(rect);
  }
  lines.sort((a, b) => a[0] - b[0]);
  const occupied = [];
  for (const [top, bottom] of lines) {
    const last = occupied.at(-1);
    if (last && last[1] > top) last[1] = Math.max(last[1], bottom);
    else occupied.push([top, bottom]);
  }
  const height = Math.max(1, Math.ceil(page.getBoundingClientRect().bottom));
  const pages = [];
  for (let top = 0, line = 0; top < height;) {
    let end = Math.min(top + pageHeight, height);
    while (line < occupied.length && occupied[line][1] <= end) line++;
    const crossed = occupied[line];
    if (end < height && crossed && crossed[0] < end && crossed[0] > top + 24) end = crossed[0];
    pages.push({ top, height: end - top });
    top = end;
  }
  return pages;
}

function readImage(source) {
  return new Promise(resolve => {
    const image = new Image();
    image.onload = () => {
      try {
        const ratio = Math.min(1, 1600 / Math.max(image.naturalWidth, image.naturalHeight));
        const canvas = document.createElement("canvas");
        canvas.width = Math.max(1, Math.round(image.naturalWidth * ratio));
        canvas.height = Math.max(1, Math.round(image.naturalHeight * ratio));
        canvas.getContext("2d").drawImage(image, 0, 0, canvas.width, canvas.height);
        resolve({ data: Uint8Array.from(atob(canvas.toDataURL().split(",")[1]), c => c.charCodeAt(0)), width: canvas.width, height: canvas.height });
      } catch { resolve(null); }
    };
    image.onerror = () => resolve(null);
    image.src = source;
  });
}

export async function markdownWord(tree, assets) {
  const html = prepare(tree, assets);
  const images = new Map();
  walk(html, node => {
    const source = node.type === "element" && node.tagName === "img" && node.properties.src;
    if (source && !images.has(source)) images.set(source, readImage(source));
  });
  for (const [source, image] of images) images.set(source, await image);
  const numbering = [];

  function runs(nodes, style = {}) {
    return nodes.flatMap(node => {
      if (node.type === "text") return [new TextRun({ ...style, text: node.value })];
      const { tagName, properties = {} } = node;
      if (properties.dataDeskMath != null) return [new TextRun({ ...style, font: "Menlo", text: properties.dataDeskMath })];
      if (tagName === "br") return [new TextRun({ break: 1 })];
      if (tagName === "input") return [new TextRun({ text: properties.checked ? "☑ " : "☐ " })];
      if (tagName === "img") {
        const image = images.get(properties.src);
        if (!image) return [new TextRun({ text: properties.alt || "（图片）" })];
        const scale = Math.min(1, 590 / image.width, 740 / image.height);
        return [new ImageRun({ type: "png", data: image.data, transformation: {
          width: Math.max(1, Math.round(image.width * scale)), height: Math.max(1, Math.round(image.height * scale))
        }, altText: { title: properties.alt || "图片", description: properties.alt || "", name: properties.alt || "图片" } })];
      }
      const styles = { ...style, ...({ strong: { bold: true }, em: { italics: true }, del: { strike: true },
        u: { underline: {} }, mark: { highlight: "yellow" },
        code: { font: "Menlo" } })[tagName] };
      const result = runs(childrenOf(node), styles);
      if (tagName === "a" && safeHref(properties.href) && !properties.href.startsWith("#")) {
        return [new ExternalHyperlink({ link: properties.href, children: runs(childrenOf(node), { ...styles, style: "Hyperlink" }) })];
      }
      return result;
    });
  }

  function blocks(nodes, depth = 0, paragraphOptions = {}) {
    return nodes.flatMap(node => {
      if (node.type === "text" && !node.value.trim()) return [];
      const { tagName, properties = {} } = node;
      const children = childrenOf(node);
      if (tagName === "ul" || tagName === "ol") {
        const level = Math.min(8, depth);
        const reference = `list-${numbering.length}`;
        const ordered = tagName === "ol";
        numbering.push({ reference, levels: [{ level, format: ordered ? LevelFormat.DECIMAL : LevelFormat.BULLET,
          text: ordered ? `%${level + 1}.` : "•", start: properties.start || 1,
          alignment: AlignmentType.LEFT, style: { paragraph: { indent: { left: 420 + level * 320, hanging: 260 } } }
        }] });
        return children.filter(item => item.tagName === "li").flatMap(item => {
          const rows = childrenOf(item).filter(child => child.type !== "text" || child.value.trim());
          const head = rows[0]?.tagName === "p" ? childrenOf(rows.shift()) : rows.filter(child => child.tagName !== "ol" && child.tagName !== "ul");
          const rest = rows.filter(child => !head.includes(child));
          return [new Paragraph({ numbering: { reference, level }, children: runs(head) }), ...blocks(rest, depth + 1)];
        });
      }
      if (tagName === "table") {
        const rows = children.filter(child => child.tagName === "thead" || child.tagName === "tbody")
          .flatMap(part => childrenOf(part).filter(row => row.tagName === "tr").map(row => [row, part.tagName === "thead"]));
        return [new Table({ width: { size: 100, type: WidthType.PERCENTAGE }, rows: rows.map(([row, header]) =>
          new TableRow({ tableHeader: header, cantSplit: true, children: childrenOf(row)
            .filter(cell => cell.tagName === "th" || cell.tagName === "td").map(cell => new TableCell({
              margins: { top: 85, bottom: 85, left: 140, right: 140 },
              children: [new Paragraph({ alignment: cell.properties.align || AlignmentType.LEFT,
                children: runs(childrenOf(cell), { bold: header }) })]
            })) })) })];
      }
      if (tagName === "blockquote") return blocks(children, depth, { indent: { left: 360 } });
      if (tagName === "pre" || properties.dataDeskMath != null) {
        const source = properties.dataDeskMath ?? plain(node);
        return source.split("\n").map(line => new Paragraph({
          children: [new TextRun({ font: "Menlo", text: line })], spacing: { after: 0 }
        }));
      }
      if (tagName === "hr") return [new Paragraph({
        border: { bottom: { color: "BBBBBB", size: 4, style: BorderStyle.SINGLE, space: 3 } }
      })];
      if (tagName === "section") return blocks(children, depth, paragraphOptions);
      const heading = /^h([1-6])$/.exec(tagName);
      return [new Paragraph({ ...paragraphOptions, heading: heading ? headings[Number(heading[1]) - 1] : undefined,
        keepNext: Boolean(heading), children: runs(tagName === "p" || heading ? children : [node]) })];
    });
  }
  const content = blocks(childrenOf(html));
  const document = new Document({
    numbering: { config: numbering },
    styles: { default: {
      document: { run: { font: fonts, size: 24, color: "222222" }, paragraph: { spacing: { after: 120, line: 264 } } },
      heading1: { run: { font: fonts, color: "222222", size: 36, bold: true } },
      heading2: { run: { font: fonts, color: "222222", size: 30, bold: true } }
    } },
    sections: [{ properties: { page: { margin: { top: 1100, right: 1100, bottom: 1100, left: 1100 } } },
      children: content.length ? content : [new Paragraph("")] }]
  });
  return Packer.toBase64String(document);
}
