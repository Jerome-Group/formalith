"use strict";

const target = document.getElementById("document");
function symbolDetails(node) {
    const symbol = node?.closest("[data-notation]");
    if (!symbol || symbol.closest("button,a,summary")) return null;
    const rect = symbol.getBoundingClientRect();
    return { symbol: symbol.textContent, name: symbol.dataset.notation,
        x: (rect.left + rect.width / 2) / Math.max(1, innerWidth),
        y: (rect.top + rect.height / 2) / Math.max(1, innerHeight) };
}
target.addEventListener("click", event => {
    if (event.defaultPrevented || !getSelection()?.isCollapsed) return;
    const details = symbolDetails(event.target);
    if (details) window.webkit?.messageHandlers.notation?.postMessage(details);
});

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
    setInline(prompt, part.question);
    summary.append(title, prompt);
    details.append(summary);
    if (part.submittedExcerpt) {
        const label = document.createElement("p");
        label.className = "entry-label";
        label.textContent = "Passage sent";
        details.append(label, mathBlock(part.submittedExcerpt));
    }
    return details;
}

function headingText(node) {
    const copy = node.cloneNode(true);
    copy.querySelectorAll(".katex-mathml, .pan-note, .stamp, .marker").forEach(item => item.remove());
    return copy.textContent.replace(/\s+/g, " ").trim().slice(0, 140);
}

let stops = [];
let lastPlace;
let selectedPlace;
let timer;

function indexArticle(sections, parts) {
    stops = [];
    const items = [];
    const labels = new Map();
    for (const {label} of parts) if (label) labels.set(label, (labels.get(label) ?? 0) + 1);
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
            add(section, headingText(section.querySelector(".prompt")), part.label);
        } else if (!i || part.label || part.role === "Heading") {
            const name = part.label || (part.role === "Heading" ? headingText(section.querySelector("h2")) : "Beginning");
            const paragraph = section.querySelector(".statement");
            const lead = paragraph?.querySelector("strong:not(.statement-name), em:not(.statement-name)");
            if (labels.get(name) > 1 && paragraph) {
                const text = headingText(lead || paragraph).replace(statementName, "").trim();
                add(section, text || name, text ? name : null);
            } else {
                add(section, name.slice(0, 140));
            }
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
    return items;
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
        section.className = part.question != null || part.lesson ? "entry lesson" : "entry";
        if (part.id) section.id = part.id;
        section.append(mathBlock(part.text, part.role));
        linkCitations(section, part.links, text => {
            window.webkit?.messageHandlers.citation?.postMessage({index, text});
        });
        if (part.question != null) {
            if (layout.reader) lessonOutline(section, part.text, heading => heading.scrollIntoView({block: "start"}));
            if (part.discussions?.length) {
                const nav = document.createElement("nav");
                nav.className = "outcomes";
                nav.setAttribute("aria-label", "Related replies");
                for (const {id, label} of part.discussions) {
                    const button = document.createElement("button");
                    button.className = "citation";
                    button.textContent = label;
                    button.addEventListener("click", () => goToSection(id, 0));
                    nav.append(button);
                }
                section.prepend(nav);
            }
            section.prepend(questionHeader(part));
        }
        if (part.status) {
            const status = document.createElement("p");
            status.className = "status";
            status.textContent = part.status;
            section.append(status);
        }
        if (part.outcomes?.length) {
            const nav = document.createElement("nav");
            nav.className = "outcomes";
            nav.setAttribute("aria-label", "Sources and saved work");
            const group = document.createElement("details");
            const summary = document.createElement("summary");
            summary.textContent = "Saved work (" + part.grouped + ")";
            group.append(summary);
            part.outcomes.forEach(({label, status}, outcome) => {
                const link = document.createElement("button");
                link.className = status ? "citation review" : "citation";
                link.textContent = status ? label + " · " + status : label;
                link.addEventListener("click", () => {
                    window.webkit?.messageHandlers.citation?.postMessage({index, outcome});
                });
                if (outcome >= part.outcomes.length - part.grouped) group.append(link);
                else nav.append(link);
            });
            if (part.grouped) nav.append(group);
            section.append(nav);
        }
        for (const value of [part.usage, part.total]) {
            if (!value) continue;
            const info = document.createElement("footer");
            info.className = "usage";
            info.textContent = value;
            section.append(info);
        }
        if (part.directions?.length === 3) {
            const nav = document.createElement("nav");
            nav.className = "directions";
            nav.setAttribute("aria-label", "Next questions");
            const label = document.createElement("span");
            label.textContent = "Where next?";
            nav.append(label);
            part.directions.forEach((suggestion, direction) => {
                const button = document.createElement("button");
                button.type = "button";
                setInline(button, suggestion);
                button.querySelectorAll("a").forEach(link => link.replaceWith(...link.childNodes));
                button.addEventListener("click", () => window.webkit?.messageHandlers.citation?.postMessage({index, direction}));
                nav.append(button);
            });
            section.append(nav);
        }
        return section;
    });
    target.replaceChildren(...sections);
    numberCitations(target);
    if (layout.heading) {
        const title = document.createElement("h1");
        setInline(title, layout.heading);
        target.prepend(title);
    }
    if (layout.subtitle) {
        const subtitle = document.createElement("span");
        subtitle.className = "entry-label";
        subtitle.textContent = layout.subtitle;
        target.prepend(subtitle);
    }
    nameSymbols(target, true);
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
    bridge.postMessage({ block: start.id, quote: passageText(selection.getRangeAt(0).cloneContents()).slice(0, 16000) });
});

function visibleExcerpt() {
    const blocks = document.querySelectorAll(".entry > h2, .entry > pre, .entry > div > :not(ol,ul), .entry > div > :is(ol,ul) > li");
    const text = [];
    for (const block of blocks) {
        const bounds = block.getBoundingClientRect();
        if (bounds.bottom < 0 || bounds.top >= window.innerHeight) continue;
        text.push(passageText(block.cloneNode(true), true));
    }
    return text.join("\n\n");
}
