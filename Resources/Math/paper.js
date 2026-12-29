"use strict";
const paper = document.getElementById("paper");
const bridge = (name, value) => window.webkit.messageHandlers.paper.postMessage({ name, value });
const md = window.markdownit({ html: false, linkify: false, typographer: false }).disable("image");
const pairs = [["$$", "$$"], ["\\[", "\\]"], ["\\(", "\\)"], ["$", "$"]];
const escaped = (text, i) => {
  let slashes = 0;
  while (i > 0 && text[--i] === "\\") slashes++;
  return slashes % 2 === 1;
};
function typeset(source, displayMode) {
  const markup = katex.renderToString(source, {
    displayMode, throwOnError: false, strict: "ignore", trust: false,
    maxExpand: 800, maxSize: 32, errorColor: "#be6648",
    macros: { "\\R": "\\mathbb{R}", "\\C": "\\mathbb{C}", "\\Z": "\\mathbb{Z}",
      "\\Q": "\\mathbb{Q}", "\\N": "\\mathbb{N}", "\\F": "\\mathbb{F}" }
  });
  return displayMode ? '<div class="formula">' + markup + '</div>' : markup;
}
md.inline.ruler.before("escape", "math", (state, silent) => {
  const text = state.src;
  const pair = pairs.find(([open]) => text.startsWith(open, state.pos));
  if (!pair) return false;
  const [open, close] = pair;
  const start = state.pos + open.length;
  if (open === "$" && /\s/.test(text[start])) return false;
  let end = text.indexOf(close, start);
  while (end !== -1 && escaped(text, end)) end = text.indexOf(close, end + 1);
  if (end <= start || end + close.length > state.posMax) return false;
  if (open === "$" && (/\s/.test(text[end - 1]) || /\d/.test(text[end + 1]))) return false;
  if (!silent) {
    const token = state.push("math", "math", 0);
    token.content = text.slice(start, end);
    token.block = open === "$$" || open === "\\[";
  }
  state.pos = end + close.length;
  return true;
});
md.block.ruler.before("fence", "displayMath", (state, line, end, silent) => {
  const first = state.bMarks[line] + state.tShift[line];
  const open = state.src.slice(first, first + 2);
  if (open !== "$$" && open !== "\\[") return false;
  const close = open === "$$" ? "$$" : "\\]";
  let last = line;
  while (last < end && !state.src.slice(last === line ? first + 2 : state.bMarks[last], state.eMarks[last]).trimEnd().endsWith(close)) last++;
  if (last === end) return false;
  if (silent) return true;
  const token = state.push("math", "math", 0);
  token.content = state.src.slice(first + 2, state.eMarks[last]).trimEnd().slice(0, -2);
  token.block = true;
  state.line = last + 1;
  return true;
}, { alt: ["paragraph"] });
md.renderer.rules.math = (tokens, i) => typeset(tokens[i].content, tokens[i].block);
function measure() {
  bridge("height", Math.ceil(paper.getBoundingClientRect().height));
}
function render(sections, size, reading, current) {
  paper.style.fontSize = size + "px";
  paper.classList.toggle("reading", reading);
  const existing = new Map(Array.from(paper.children, item => [item.dataset.id || "", item]));
  const previous = paper.querySelector(".current")?.dataset.id;
  let target;
  sections.forEach(({key, source, links}, index) => {
    const item = existing.get(key) || document.createElement("section");
    if (key) item.dataset.id = key;
    existing.delete(key);
    const signature = JSON.stringify(links);
    if (item.source !== source || item.signature !== signature) {
      item.signature = signature;
      item.source = source;
      try { item.innerHTML = md.render(source); } catch (_) { item.textContent = source; }
      linkCitations(item, links, text => bridge("citation", { id: key, text }));
      for (const math of item.querySelectorAll(".katex")) math.title = "Option-click to copy LaTeX";
    }
    item.classList.toggle("current", !!key && current === key);
    if (current && key === current && previous !== current && (previous || index > 0)) target = item;
    if (paper.children[index] !== item) paper.insertBefore(item, paper.children[index] || null);
  });
  for (const stale of existing.values()) stale.remove();
  measure();
  document.fonts.ready.then(() => {
    measure();
    if (target?.isConnected && target.classList.contains("current")) {
      bridge("reveal", {y: target.offsetTop, height: target.offsetHeight});
    }
  });
}
new ResizeObserver(measure).observe(paper);
paper.addEventListener("click", event => {
  const formula = event.target.closest(".katex")?.querySelector("annotation")?.textContent;
  if (formula && event.altKey) {
    bridge("formula", formula);
    return;
  }
  const link = event.target.closest("a");
  if (link) {
    event.preventDefault();
    bridge("link", link.getAttribute("href"));
    return;
  }
  const id = event.target.closest("section")?.dataset.id;
  if (id && !window.getSelection()?.toString()) bridge(event.detail > 1 ? "edit" : "select", id);
});
function selectedPassage() {
  const selection = window.getSelection();
  if (!selection?.rangeCount || selection.isCollapsed) return {id: "", quote: ""};
  const start = selection.anchorNode?.parentElement?.closest("section");
  const end = selection.focusNode?.parentElement?.closest("section");
  const range = selection.getRangeAt(0);
  const text = range.cloneContents();
  for (const node of text.querySelectorAll(".katex")) {
    const formula = node.querySelector("annotation")?.textContent;
    if (formula) node.replaceWith("$" + formula + "$");
    else node.querySelector(".katex-mathml")?.remove();
  }
  for (const p of text.querySelectorAll("p,li,br,div,h1,h2,h3,tr")) p.after("\n");
  const quote = (text.textContent || selection.toString()).trim();
  return {id: start === end ? start?.dataset.id || "" : "", quote};
}
paper.addEventListener("mouseup", event => {
  if (window.canSelectPassage && event.button === 0) bridge("quote", selectedPassage());
});
document.addEventListener("keyup", () => {
  if (window.canSelectPassage) bridge("quote", selectedPassage());
});
