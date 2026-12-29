"use strict";
const paper = document.getElementById("paper");
const bridge = (name, value) => window.webkit.messageHandlers.paper.postMessage({ name, value });
function measure() {
  bridge("height", Math.ceil(paper.getBoundingClientRect().height));
}
function render(sections, size, reading, current) {
  paper.style.fontSize = size + "px";
  paper.classList.toggle("reading", reading);
  const existing = new Map(Array.from(paper.children, (item, index) => [item.dataset.id || index, item]));
  const previous = paper.querySelector(".current")?.dataset.id;
  let target;
  sections.forEach(({key, source, links, role}, index) => {
    const item = existing.get(key || index) || document.createElement("section");
    if (key) item.dataset.id = key;
    existing.delete(key || index);
    const signature = JSON.stringify([links, role]);
    if (item.source !== source || item.signature !== signature) {
      item.signature = signature;
      item.source = source;
      item.replaceChildren(mathBlock(source, role));
      linkCitations(item, links, text => bridge("citation", { id: key, text }));
      for (const math of item.querySelectorAll(".katex")) math.title = "Option-click to copy LaTeX";
    }
    item.classList.toggle("current", !!key && current === key);
    if (current && key === current && previous !== current && (previous || index > 0)) target = item;
    if (paper.children[index] !== item) paper.insertBefore(item, paper.children[index] || null);
  });
  for (const stale of existing.values()) stale.remove();
  numberCitations(paper);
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
  const quote = passageText(range.cloneContents());
  return {id: start === end ? start?.dataset.id || "" : "", quote};
}
paper.addEventListener("mouseup", event => {
  if (window.canSelectPassage && event.button === 0) bridge("quote", selectedPassage());
});
document.addEventListener("keyup", () => {
  if (window.canSelectPassage) bridge("quote", selectedPassage());
});
