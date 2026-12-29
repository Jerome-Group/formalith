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

function questionHeader(part) {
    const details = document.createElement("details");
    details.className = "question";
    details.open = !part.text;
    const summary = document.createElement("summary");
    const title = document.createElement("span");
    title.className = "entry-label";
    title.textContent = part.label;
    const stamp = document.createElement("span");
    stamp.className = "stamp";
    stamp.textContent = part.stamp;
    title.append(stamp);
    const prompt = document.createElement("span");
    prompt.className = "prompt";
    prompt.textContent = part.question;
    summary.append(title, prompt);
    details.append(summary);
    return details;
}

function headingText(node) {
    const copy = node.cloneNode(true);
    copy.querySelectorAll(".katex-mathml, .pan-note, .stamp").forEach(item => item.remove());
    return copy.textContent.replace(/\s+/g, " ").trim().slice(0, 140);
}

let stops = [];
let lastPlace;
let selectedPlace;
let timer;

function indexArticle(sections, parts) {
    stops = [];
    const items = [];
    function add(node, title, caption, nested) {
        if (!node.id) node.id = "part-" + stops.length;
        stops.push(node);
        const item = {id: node.id, title};
        if (caption) item.caption = caption;
        if (nested) item.nested = "yes";
        items.push(item);
    }
    sections.forEach((section, i) => {
        const part = parts[i];
        const headings = [...section.querySelectorAll("h1,h2,h3,h4")];
        if (part.question != null) {
            add(section, part.question.slice(0, 140), part.label);
        } else if (!i || part.label || part.role === "Heading") {
            const name = part.label || (part.role === "Heading" ? part.text : "Beginning");
            add(section, name.slice(0, 140));
        }
        if (part.role === "Heading") return;
        for (const heading of headings) add(heading, headingText(heading), null, true);
        if (!headings.length && part.role === "Proof") {
            const steps = section.querySelectorAll(":scope > div > ol > li");
            steps.forEach((step, index) => {
                const title = headingText(step).split(/\s+\(|[.:]\s/)[0].slice(0, 80);
                add(step, (index + 1) + ". " + title, null, true);
            });
        }
    });
    window.webkit?.messageHandlers.outline?.postMessage(items);
}

function topOf(node) {
    return node ? node.offsetTop : document.documentElement.scrollHeight;
}

function currentPlace() {
    if (!stops.length) return;
    if (selectedPlace && Math.abs(selectedPlace.offset - scrollY) <= 1) return selectedPlace.place;
    selectedPlace = null;
    let index = 0;
    const y = scrollY + 20;
    while (index + 1 < stops.length && topOf(stops[index + 1]) <= y) index++;
    const from = index === 0 ? 0 : topOf(stops[index]);
    const height = Math.max(1, topOf(stops[index + 1]) - from);
    return {id: stops[index].id, fraction: Math.max(0, Math.min(1, (y - from) / height))};
}

function reportPlace() {
    if (!stops.length) return;
    lastPlace = currentPlace();
    window.webkit?.messageHandlers.outline?.postMessage(lastPlace);
}

function goToSection(id, fraction) {
    const node = document.getElementById(id);
    if (!node) return;
    const index = stops.indexOf(node);
    const origin = index === 0 ? 0 : topOf(node);
    const distance = index < 0 ? 0 : topOf(stops[index + 1]) - origin;
    scrollTo(0, Math.max(0, origin + fraction * distance - 20));
    selectedPlace = index < 0 ? null : {offset: scrollY, place: {id, fraction}};
    reportPlace();
}

window.addEventListener("scroll", () => {
    if (!stops.length) return;
    clearTimeout(timer);
    timer = setTimeout(reportPlace, 130);
}, {passive: true});

window.formalithRender = function (parts, size, anchor, layout = {}) {
    const resume = currentPlace() || (anchor ? {id: anchor, fraction: 0} : layout.place);
    target.classList.toggle("reading", !!layout.reader);
    const sections = parts.map((part, index) => {
        const section = document.createElement("section");
        section.className = "entry";
        if (part.id) section.id = part.id;
        if (part.question == null && part.label) {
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
        if (part.question != null) section.prepend(questionHeader(part));
        if (part.status) {
            const status = document.createElement("p");
            status.className = "status";
            status.textContent = part.status;
            section.append(status);
        }
        if (part.outcomes?.length) {
            const nav = document.createElement("nav");
            nav.className = "outcomes";
            nav.setAttribute("aria-label", "Work from this reply");
            part.outcomes.forEach(({label, status}, outcome) => {
                const link = document.createElement("button");
                link.className = status ? "citation review" : "citation";
                link.textContent = status ? label + " · " + status : label;
                link.addEventListener("click", () => {
                    window.webkit?.messageHandlers.citation?.postMessage({index, outcome});
                });
                nav.append(link);
            });
            section.append(nav);
        }
        if (part.usage) {
            const info = document.createElement("footer");
            info.className = "usage";
            info.textContent = part.usage;
            section.append(info);
        }
        return section;
    });
    target.replaceChildren(...sections);
    if (layout.heading) {
        const title = document.createElement("h1");
        title.textContent = layout.heading;
        target.prepend(title);
    }
    if (layout.subtitle) {
        const subtitle = document.createElement("span");
        subtitle.className = "entry-label";
        subtitle.textContent = layout.subtitle;
        target.prepend(subtitle);
    }
    target.style.setProperty("--reading-size", size + "px");
    if (anchor) document.getElementById(anchor)?.setAttribute("aria-current", "location");
    fitMath();
    if (layout.reader) indexArticle(sections, parts);
    document.fonts.ready.then(() => {
        fitMath();
        if (resume) goToSection(resume.id, resume.fraction);
        else if (layout.reader) reportPlace();
    });
    requestAnimationFrame(report);
};

function fitMath() {
    const expressions = [...target.querySelectorAll(".katex-display, .math-inline")];
    target.querySelectorAll(".pan-note").forEach(note => note.remove());
    for (const node of expressions) {
        node.classList.remove("wide", "compact");
        node.style.fontSize = "";
        node.removeAttribute("aria-label");
        node.removeAttribute("role");
    }
    for (const table of target.querySelectorAll('table')) table.removeAttribute('aria-label');
    const measured = expressions.map(node => {
        const column = node.closest("p,li,div,h1,h2,h3,h4,section") || target;
        const available = node.classList.contains("math-inline") ? column.clientWidth : node.clientWidth;
        const width = node.querySelector(".katex")?.getBoundingClientRect().width || 0;
        return {node, available, width};
    });
    for (const {node, available, width} of measured) {
        if (!available || width <= available || node.closest("table")) continue;
        if (node.classList.contains("katex-display")) node.classList.add("compact");
    }
    for (const {node, available, width} of measured) {
        if (!available || width <= available || node.closest("table")) continue;
        const natural = node.querySelector(".katex").getBoundingClientRect().width;
        const scale = Math.min(1, (available - 2) / natural);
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

let lastWidth;
window.addEventListener("resize", () => {
    if (lastWidth === innerWidth) return;
    lastWidth = innerWidth;
    fitMath();
    if (lastPlace) goToSection(lastPlace.id, lastPlace.fraction);
});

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

function visibleExcerpt() {
    const blocks = document.querySelectorAll(".entry > h2, .entry > pre, .entry > div > :not(ol,ul), .entry > div > :is(ol,ul) > li");
    const text = [];
    for (const block of blocks) {
        const bounds = block.getBoundingClientRect();
        if (bounds.bottom < 0 || bounds.top >= window.innerHeight) continue;
        const copy = block.cloneNode(true);
        copy.querySelectorAll(".pan-note").forEach(item => item.remove());
        copy.querySelectorAll(".katex").forEach(item => {
            const tex = item.querySelector("annotation")?.textContent;
            if (tex) item.replaceWith("$" + tex + "$");
        });
        text.push(copy.textContent.trim());
    }
    return text.join("\n\n");
}
