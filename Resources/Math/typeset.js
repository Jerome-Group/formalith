"use strict";

const markdown = window.markdownit({ html: false, linkify: true, typographer: false });
markdown.disable("image");

const equationOptions = () => ({
    output: "htmlAndMathml",
    throwOnError: false,
    trust: false,
    maxExpand: 512,
    maxSize: 30,
    strict: "ignore",
    macros: {
        "\\R": "\\mathbb{R}", "\\C": "\\mathbb{C}", "\\Z": "\\mathbb{Z}",
        "\\Q": "\\mathbb{Q}", "\\N": "\\mathbb{N}", "\\F": "\\mathbb{F}"
    }
});

function renderEquation(source, display) {
    const html = katex.renderToString(source, { ...equationOptions(), displayMode: display });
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

// A short power is common in a question or an automatically named chat.
// Only recognise whole expressions in prose. Links, code and explicit math
// retain their own parser, including when the note becomes a LaTeX paper.
markdown.core.ruler.after("linkify", "formalith_powers", state => {
    const power = /(^|[\s([{,:])(\d{1,12}|[A-Za-z])\^(-?\d{1,8})(\s*[+-]\s*\d{1,12})?(?=$|[\s)\]},:;!?]|\.(?!\w))/g;
    for (const block of state.tokens) {
        if (block.type !== "inline" || !block.content.includes("^")) continue;
        let inLink = false;
        block.children = block.children.flatMap(token => {
            if (token.type === "link_open") inLink = true;
            if (token.type === "link_close") inLink = false;
            if (inLink || token.type !== "text" || !token.content.includes("^")) return [token];
            const parts = [];
            function append(type, content) {
                if (!content) return;
                const part = new state.Token(type, "", 0);
                part.level = token.level;
                part.content = content;
                if (type === "formalith_math") part.meta = { display: false };
                parts.push(part);
            }
            let start = 0;
            for (const match of token.content.matchAll(power)) {
                const [raw, prefix, base, exponent, tail = ""] = match;
                append("text", token.content.slice(start, match.index + prefix.length));
                append("formalith_math", base + "^" + (exponent.length === 1 ? exponent : "{" + exponent + "}") + tail);
                start = match.index + raw.length;
            }
            if (!parts.length) return [token];
            append("text", token.content.slice(start));
            return parts;
        });
    }
});

markdown.renderer.rules.formalith_math = function (tokens, index) {
    const token = tokens[index];
    return renderEquation(token.content, token.meta.display);
};

markdown.block.ruler.before("fence", "displayMath", (state, line, end, silent) => {
    const first = state.bMarks[line] + state.tShift[line];
    const open = state.src.slice(first, first + 2);
    if (open !== "$$" && open !== "\\[") return false;
    const close = open === "$$" ? "$$" : "\\]";
    let last = line;
    while (last < end && !state.src.slice(last === line ? first + 2 : state.bMarks[last], state.eMarks[last]).trimEnd().endsWith(close)) last++;
    if (last === end) return false;
    if (silent) return true;
    const token = state.push("formalith_math", "", 0);
    token.content = state.src.slice(first + 2, state.eMarks[last]).trimEnd().slice(0, -2);
    token.meta = { display: true };
    state.line = last + 1;
    return true;
}, { alt: ["paragraph"] });

function keepPunctuationWithMath(element) {
    for (const expression of element.querySelectorAll(".math-inline")) {
        const left = expression.previousSibling;
        const right = expression.nextSibling;
        if (left?.nodeType === Node.TEXT_NODE) {
            const open = left.data.match(/[([“‘]+$/)?.[0];
            if (open) expression.prepend(left.splitText(left.length - open.length));
        }
        if (right?.nodeType === Node.TEXT_NODE) {
            const close = right.data.match(/^[)\].,;:!?…”’]+/)?.[0];
            if (close) {
                right.splitText(close.length);
                expression.append(right);
            }
        }
    }
}

function setInline(element, text) {
    try {
        element.innerHTML = markdown.renderInline(text);
        keepPunctuationWithMath(element);
    } catch {
        element.textContent = text;
    }
}

const statementName = /^(Theorem|Proposition|Lemma|Corollary|Definition|Example|Remark|Warning|Assumption|Observation|Proof|Question|Solution|Notation|Check yourself)(?:\s+\d+(?:\.\d+)*)?[.:](?=\s|$)/;

function styleStatement(paragraph, role) {
    const first = paragraph.firstChild;
    const lead = first?.nodeType === Node.TEXT_NODE ? first : first?.matches?.("strong, em") ? first.firstChild : null;
    const match = lead?.nodeValue?.match(statementName);
    if (!role && !match) return;
    const kind = match?.[1] || role;
    paragraph.classList.add("statement", kind.replace(" ", "-"));
    if (match || (kind === "Proof" && /^Proof (?:of|that) /i.test(lead?.nodeValue))) {
        const count = match?.[0].length || kind.length;
        if (lead !== first && lead.length === count) {
            first.classList.add("statement-name");
        } else {
            const label = document.createElement("span");
            label.className = "statement-name";
            label.textContent = lead.nodeValue.slice(0, count);
            lead.splitText(count);
            lead.replaceWith(label);
        }
    } else {
        const label = document.createElement("span");
        label.className = "statement-name";
        label.textContent = role + ".";
        paragraph.prepend(label, " ");
    }
}

function mathBlock(text, role) {
    if (role === "Code") {
        const pre = document.createElement("pre");
        const code = document.createElement("code");
        code.textContent = text;
        pre.append(code);
        return pre;
    }
    if (role === "Heading") {
        const heading = document.createElement("h2");
        setInline(heading, text);
        return heading;
    }
    const body = document.createElement("div");
    body.className = "prose";
    try {
        body.innerHTML = role === "Equation" ? renderEquation(text.trim(), true) : markdown.render(text);
    } catch {
        body.textContent = text;
    }
    const named = role && !["Paragraph", "Equation"].includes(role);
    if (named && !body.firstElementChild?.matches("p")) body.prepend(document.createElement("p"));
    for (const paragraph of body.querySelectorAll(":scope > p")) {
        styleStatement(paragraph, named && paragraph === body.firstElementChild ? role : null);
    }
    keepPunctuationWithMath(body);
    return body;
}

function passageText(fragment) {
    fragment.querySelectorAll(".marker, .citation-status, .pan-note").forEach(item => item.remove());
    for (const node of fragment.querySelectorAll(".katex")) {
        const formula = node.querySelector("annotation")?.textContent;
        if (formula) node.replaceWith("$" + formula + "$");
        else node.querySelector(".katex-mathml")?.remove();
    }
    for (const p of fragment.querySelectorAll("p,li,br,div,h1,h2,h3,tr")) p.after("\n");
    return fragment.textContent.trim();
}
