"use strict";
function citationBoundary(source, start, text) {
  if (text.startsWith("[[")) return true;
  const word = /[\p{L}\p{N}_]/u;
  const end = start + text.length;
  if (word.test(text[0]) && start && word.test(source[start - 1])) return false;
  if (word.test(text.at(-1)) && end < source.length && word.test(source[end])) return false;
  return !(/\d$/.test(text) && /^\.\d/.test(source.slice(end)));
}

function linkCitations(root, links, follow) {
  if (!links?.length) return;
  const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
    acceptNode: node => node.parentElement.closest("a, button, pre, .katex") ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT
  });
  const nodes = [];
  while (walker.nextNode()) nodes.push(walker.currentNode);
  for (const node of nodes) {
    const source = node.nodeValue;
    let start = 0;
    const output = document.createDocumentFragment();
    while (start < source.length) {
      let position = -1;
      let selected;
      for (const link of links) {
        if (!link.text) continue;
        let n = source.indexOf(link.text, start);
        while (n >= 0 && !citationBoundary(source, n, link.text)) {
          n = source.indexOf(link.text, n + 1);
        }
        if (n >= 0 && (position < 0 || n < position || (n === position && link.text.length > selected.text.length))) {
          position = n;
          selected = link;
        }
      }
      if (!selected) break;
      const key = selected.text.startsWith("[[");
      const button = document.createElement("button");
      button.type = "button";
      button.className = "citation";
      button.title = selected.label;
      button.textContent = key ? (selected.shortLabel || selected.label) : selected.text;
      if (key && selected.shortLabel) {
        const status = selected.status ? " · " + selected.status : "";
        button.setAttribute("aria-label", selected.label + status);
      }
      if (selected.status) {
        button.classList.add("review");
        button.textContent += " · " + selected.status;
      }
      button.onclick = event => {
        event.stopPropagation();
        follow(selected.text);
      };
      let before = source.slice(start, position);
      if (key && selected.shortLabel) {
        const page = selected.shortLabel.match(/^(p\. \d+)(?= · |$)/)?.[1];
        if (page && before.endsWith(page + " ") && citationBoundary(before, before.length - page.length - 1, page)) {
          before = before.slice(0, -page.length - 1);
        }
      }
      output.append(before, button);
      start = position + selected.text.length;
    }
    if (start > 0) {
      output.append(source.slice(start));
      node.replaceWith(output);
    }
  }
}
