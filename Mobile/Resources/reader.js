"use strict";

const target = document.getElementById("document");
const markdown = window.markdownit({ html: false, linkify: true, typographer: false });
markdown.disable("image");

function renderEquation(source, display) {
    return katex.renderToString(source, {
        displayMode: display,
        output: "htmlAndMathml",
        throwOnError: false,
        trust: false,
        maxExpand: 512,
        maxSize: 30,
        strict: "ignore"
    });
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
    requestAnimationFrame(report);
};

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
