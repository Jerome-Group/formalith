"use strict";

const target = document.getElementById("document");
const markdown = window.markdownit({ html: false, linkify: true, typographer: false });
markdown.disable("image");

function renderEquation(source, display) {
    const html = katex.renderToString(source, {
        displayMode: display,
        output: "htmlAndMathml",
        throwOnError: false,
        trust: false,
        maxExpand: 512,
        maxSize: 30,
        strict: "ignore"
    });
    return display ? html : '<span class="math-inline">' + html + '</span>';
}

const delimiters = [
    ["\\[", "\\]", true],
    ["\\(", "\\)", false],
    ["$$", "$$", true],
    ["$", "$", false]
];

function escaped(source, position) {
    let count = 0;
    while (position > 0 && source[--position] === "\\") count++;
    return count % 2 === 1;
}

markdown.inline.ruler.before("escape", "formalith_math", function (state, silent) {
    const start = state.pos;
    const delimit = delimiters.find(([open]) => state.src.startsWith(open, start));
    if (!delimit) return false;
    const [open, close, display] = delimit;
    const contentStart = start + open.length;
    let end = state.src.indexOf(close, contentStart);
    while (end >= 0 && escaped(state.src, end)) end = state.src.indexOf(close, end + close.length);
    if (end < 0 || end + close.length > state.posMax) return false;
    const source = state.src.slice(contentStart, end);
    if (!source.trim() || (open === "$" && (/^\s|\s$|\n/.test(source) || /\d/.test(state.src[end + 1] || "")))) return false;
    if (!silent) {
        const token = state.push("formalith_math", "", 0);
        token.content = source;
        token.meta = { display };
    }
    state.pos = end + close.length;
    return true;
});

markdown.renderer.rules.formalith_math = function (tokens, index) {
    const token = tokens[index];
    return renderEquation(token.content, token.meta.display);
};

window.formalithRender = function (parts, size, anchor) {
    const sections = parts.map((part, index) => {
        const section = document.createElement("section");
        section.className = "entry";
        if (part.id) section.id = part.id;
        if (part.label) {
            const label = document.createElement("span");
            label.className = "entry-label";
            label.textContent = part.label;
            section.append(label);
        }
        if (part.role === "Code") {
            const pre = document.createElement("pre");
            const code = document.createElement("code");
            code.textContent = part.text;
            pre.append(code);
            section.append(pre);
        } else if (part.role === "Heading") {
            const heading = document.createElement("h2");
            heading.textContent = part.text;
            section.append(heading);
        } else {
            const prose = document.createElement("div");
            prose.innerHTML = part.role === "Equation"
                ? renderEquation(part.text.trim(), true)
                : markdown.render(part.text);
            section.append(prose);
        }
        linkCitations(section, part.links, text => {
            window.webkit?.messageHandlers.citation?.postMessage({index, text});
        });
        return section;
    });
    target.replaceChildren(...sections);
    target.style.setProperty("--reading-size", size + "px");
    if (anchor) document.getElementById(anchor)?.setAttribute("aria-current", "location");
    fitMath();
    document.fonts.ready.then(fitMath);
    requestAnimationFrame(report);
};

function fitMath() {
    const expressions = [...target.querySelectorAll(".katex-display, .math-inline")];
    target.querySelectorAll(".pan-note").forEach(note => note.remove());
    for (const node of expressions) {
        node.classList.remove("wide");
        node.style.fontSize = "";
        node.removeAttribute("aria-label");
        node.removeAttribute("role");
    }
    const measured = expressions.map(node => {
        const column = node.closest("p,li,div,h1,h2,h3,h4,section") || target;
        const available = node.classList.contains("math-inline") ? column.clientWidth : node.clientWidth;
        const width = node.querySelector(".katex")?.getBoundingClientRect().width || 0;
        return {node, available, width};
    });
    for (const {node, available, width} of measured) {
        if (!available || width <= available || node.closest("table")) continue;
        const scale = (available - 2) / width;
        if (scale >= .79) node.style.fontSize = scale + "em";
        else node.classList.add("wide");
    }
    for (const node of target.querySelectorAll(".wide, table")) {
        if (node.scrollWidth <= node.clientWidth + 1) continue;
        const description = node.matches("table") ? "table" : "formula";
        if (description === "formula") node.setAttribute("role", "region");
        node.setAttribute("aria-label", "Scrollable " + description);
        const note = document.createElement("span");
        note.className = "pan-note";
        note.setAttribute("aria-hidden", "true");
        note.textContent = "↔ Swipe across the " + description;
        node.after(note);
    }
    report();
}

window.addEventListener("resize", fitMath);

function report() {
    window.webkit?.messageHandlers.size?.postMessage(Math.ceil(target.getBoundingClientRect().height));
}
new ResizeObserver(report).observe(target);
document.fonts.ready.then(report);

document.addEventListener("selectionchange", function () {
    const selection = window.getSelection();
    const bridge = window.webkit?.messageHandlers.passage;
    if (!selection || !bridge) return;
    const section = node => (node?.nodeType === Node.TEXT_NODE ? node.parentElement : node)?.closest?.("section.entry");
    const start = section(selection.anchorNode);
    const end = section(selection.focusNode);
    if (selection.isCollapsed || !start?.id || start !== end) {
        bridge.postMessage({ block: "", quote: "" });
        return;
    }
    bridge.postMessage({ block: start.id, quote: selection.toString().trim().slice(0, 16000) });
});
