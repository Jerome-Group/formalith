"use strict";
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
        const n = source.indexOf(link.text, start);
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
      button.textContent = key ? selected.label : selected.text;
      if (selected.status) {
        button.classList.add("review");
        button.textContent += " · " + selected.status;
      }
      button.onclick = event => {
        event.stopPropagation();
        follow(selected.text);
      };
      output.append(source.slice(start, position), button);
      start = position + selected.text.length;
    }
    if (start > 0) {
      output.append(source.slice(start));
      node.replaceWith(output);
    }
  }
}
