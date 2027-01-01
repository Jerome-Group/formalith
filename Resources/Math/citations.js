"use strict";
function citationBoundary(source, start, text) {
  if (text.startsWith("[[")) return true;
  const word = /[\p{L}\p{N}_]/u;
  const end = start + text.length;
  if (word.test(text[0]) && start && word.test(source[start - 1])) return false;
  if (word.test(text.at(-1)) && end < source.length && word.test(source[end])) return false;
  return !(/\d$/.test(text) && /^\.\d/.test(source.slice(end)));
}

function citationGap(name, gap, key) {
  if (!name || name.status || key.status || name.text.startsWith("[[")) return { gap };
  const covered = key.coveredBy?.includes(name.text);
  if (/^\s*[.,;:]?\s*$/.test(gap)) return covered ? { gap: gap.trimEnd(), covered } : { gap };
  const location = gap.match(/(?:,\s*|\s+on\s+)(?:printed\s+)?p\.\s*([\w-]+)(?:,\s*§([\d.]*\d))?([.,;:]?)\s*$/i);
  if (!location || location[1] !== key.page) return { gap };
  if (location[2] && !key.text.endsWith(":s" + location[2] + "]]")) return { gap };
  const prior = gap.slice(0, location.index);
  if (prior && (!covered || !location[0].startsWith(",") || /[;.!?,:]/.test(prior))) return { gap };
  return { gap: prior + location[3] + (covered ? "" : " "), covered };
}

function keepPunctuation(button) {
  if (button.classList.contains("review") || button.textContent.length > 30) return;
  const before = button.previousSibling;
  const after = button.nextSibling;
  const prefix = button.classList.contains("marker") ? /(?<![\p{L}\p{N}])[\p{L}\p{N}]{1,18}[.,;:]? $/u : /\($/;
  const opening = before?.nodeValue?.match(prefix)?.[0] || "";
  const closing = after?.nodeValue?.match(/^[).,;:!?]+/)?.[0] || "";
  if (!opening && !closing) return;
  if (opening) before.deleteData(before.length - opening.length, opening.length);
  if (closing) after.deleteData(0, closing.length);
  const group = document.createElement("span");
  group.className = "citation-group";
  button.replaceWith(group);
  group.append(opening, button, closing);
}

function linkCitations(root, links, follow) {
  if (!links?.length) return;
  const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
    acceptNode: node => node.parentElement.closest("a, button, pre, .katex, .question, .prompt") ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT
  });
  const destinations = new WeakMap();
  const nodes = [];
  while (walker.nextNode()) nodes.push(walker.currentNode);
  for (const node of nodes) {
    const source = node.nodeValue;
    const code = node.parentElement.closest("code");
    let start = 0;
    const sibling = node.previousSibling;
    const prior = sibling?.matches?.("strong, em, .statement-name") ? sibling.lastChild : sibling;
    let previousButton = prior;
    let previous = destinations.get(previousButton);
    const output = document.createDocumentFragment();
    while (start < source.length) {
      let position = -1;
      let selected;
      for (const link of links) {
        if (!link.text || (code && link.text.startsWith("[["))) continue;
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
      const before = source.slice(start, position);
      const { gap, covered } = key ? citationGap(previous, before, selected) : { gap: before };
      start = position + selected.text.length;
      // Only disambiguate this occurrence, and only beside an actual page link.
      const qualified = !code && previous?.qualifiedBy?.includes(selected.text);
      const useTitle = qualified && key && /^[ \t\u00a0]*$/.test(gap);
      if (qualified && !key && /^[ \t\u00a0]*[,·:–—]?[ \t\u00a0]*$/.test(gap)) {
        previousButton.replaceWith(previous.text);
      }
      if (!useTitle) output.append(gap);
      if (covered) continue;
      const button = document.createElement("button");
      button.type = "button";
      button.className = "citation";
      if (window.previewCitation && (!selected.status || selected.status === "Earlier version" || selected.status === "Page only")) {
        const show = () => window.previewCitation(button, selected.text);
        const hide = () => window.previewCitation(null);
        button.addEventListener("pointerenter", show);
        button.addEventListener("pointerleave", hide);
        button.addEventListener("focus", () => { if (button.matches(":focus-visible")) show(); });
        button.addEventListener("blur", hide);
        button.addEventListener("keydown", event => { if (event.key === "Escape") hide(); });
        button.setAttribute("aria-description", selected.label);
      } else button.title = selected.label;
      if (useTitle) {
        button.textContent = previous.text;
      } else if (key) {
        button.classList.add("marker");
        button.destination = selected.marker || selected;
        button.textContent = "[1]";
        button.setAttribute("aria-label", selected.label + (selected.status ? " · " + selected.status : ""));
      } else {
        button.textContent = selected.text;
      }
      if (selected.status) {
        button.classList.add("review");
        const status = document.createElement("span");
        status.className = "citation-status";
        if (!key && selected.status === "Choose edition or passage") {
          status.textContent = " ▾";
          button.title = selected.status;
          button.setAttribute("aria-label", selected.text + " · " + selected.status);
        } else status.textContent = " · " + selected.status;
        button.append(status);
      }
      button.onclick = event => {
        event.stopPropagation();
        follow(selected.text);
      };
      destinations.set(button, selected);
      if (useTitle) previousButton.replaceWith(button);
      else output.append(button);
      previousButton = button;
      previous = selected;
    }
    if (start > 0) {
      output.append(source.slice(start));
      output.normalize();
      output.querySelectorAll("button").forEach(keepPunctuation);
      node.replaceWith(output);
    }
  }
}

function numberCitations(root) {
  const numbers = new Map();
  for (const button of root.querySelectorAll("button.citation.marker")) {
    const destination = button.destination;
    if (!numbers.has(destination)) numbers.set(destination, numbers.size + 1);
    const text = "[" + numbers.get(destination) + "]";
    if (button.firstChild.nodeValue !== text) button.firstChild.nodeValue = text;
  }
}
