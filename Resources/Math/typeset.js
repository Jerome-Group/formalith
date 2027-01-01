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

const symbolNames = new Map(Object.entries({
    "∈": "is an element of", "∉": "is not an element of", "⊆": "is a subset of", "⊂": "subset",
    "∩": "intersection", "∪": "union", "∅": "empty set", "∀": "for every", "∃": "there exists",
    "⇒": "implies", "⇔": "if and only if", "↦": "maps to", "⊗": "tensor product", "⊕": "direct sum",
    "≅": "isomorphic or congruent", "≠": "not equal", "≤": "less than or equal", "≥": "greater than or equal",
    "∑": "sum", "∏": "product", "∞": "infinity", "∂": "partial derivative", "∇": "nabla",
    "∫": "integral", "∮": "contour integral", "∝": "is proportional to", "≈": "is approximately equal to",
    "→": "right arrow", "⟶": "long right arrow", "←": "left arrow", "↔": "two-way arrow",
    "⟼": "maps to", "⟹": "implies", "⟺": "if and only if", "↪": "inclusion arrow",
    "⊇": "is a superset of", "⊋": "is a proper superset of", "⊊": "is a proper subset of",
    "∘": "composition", "⋊": "semidirect product", "⋉": "semidirect product", "±": "plus or minus",
    "∨": "logical or", "∧": "wedge", "¬": "negation", "⊥": "perpendicular or bottom",
    "∣": "vertical bar", "∤": "does not divide", "∖": "set difference", "≡": "identical or congruent",
    "ϵ": "epsilon", "ϑ": "theta", "ϕ": "phi", "ϱ": "rho", "ϰ": "kappa", "ς": "final sigma",
    "⋅": "centered dot", "×": "times or product", "÷": "division", "∓": "minus or plus",
    "∼": "tilde", "≃": "asymptotically equal or equivalent",
    "⊲": "left triangle", "⊳": "right triangle", "⊴": "left triangle with equality",
    "↠": "two-headed right arrow", "⟵": "long left arrow", "↩": "left arrow with hook",
    "∄": "there does not exist", "ℵ": "aleph", "∴": "therefore",
    "ℙ": "blackboard bold P", "𝔽": "blackboard bold F", "ℍ": "blackboard bold H",
    "ℕ": "natural numbers", "ℤ": "integers", "ℚ": "rational numbers", "ℝ": "real numbers", "ℂ": "complex numbers"
}));
const greek = "αβγδεζηθικλμνξοπρστυφχψω";
const greekNames = "alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho sigma tau upsilon phi chi psi omega".split(" ");
function notationName(value) {
    if (symbolNames.has(value)) return symbolNames.get(value);
    if (value.length !== 1) return null;
    const name = greekNames[greek.indexOf(value.toLowerCase())];
    return name && value !== value.toLowerCase() ? "capital " + name : name;
}

function nameSymbols(root, pointerTitle = false) {
    for (const symbol of root.querySelectorAll(".katex-html :is(.mord,.mbin,.mrel,.mop,.op-symbol,.amsrm)")) {
        const name = notationName(symbol.textContent);
        if (!name || symbol.closest("button,a,summary")) continue;
        symbol.dataset.notation = name;
        if (pointerTitle) symbol.title = name;
    }
}

// Only retry failed displays, never change stored work, copied TeX or citations.
function displayLayout(source) {
    const match = source.trim().match(/^\\begin\{(aligned|gathered)\}([\s\S]+)\\end\{\1\}$/);
    if (!match || /\\(?:begin|end)\{/.test(match[2])) return;
    let [, environment, rows] = match;
    // KaTeX permits one tag per row in align* and gather*, but only one per inner environment.
    if (rows.includes("\\\\") && (rows.match(/\\tag\b/g) || []).length > 1) {
        environment = environment === "aligned" ? "align*" : "gather*";
    }
    // An alignment tab inside the last boxed result is illegal. Drop only
    // the misplaced tab before the relation, keeping the whole equality boxed.
    if (match[1] === "aligned") {
        rows = rows.replace(/(\\boxed\{[a-zA-Z0-9.+()^_ -]{1,80})&(?==)/g, "$1");
    }
    if (environment === match[1] && rows === match[2]) return;
    return "\\begin{" + environment + "}" + rows + "\\end{" + environment + "}";
}

function renderEquation(source, display) {
    const html = katex.renderToString(source, { ...equationOptions(), displayMode: display });
    if (!display) return '<span class="math-inline">' + html + '</span>';
    if (!html.includes('class="katex-error"')) return html;
    const layout = displayLayout(source);
    if (!layout) return html;
    const retry = katex.renderToString(layout, { ...equationOptions(), displayMode: true });
    if (retry.includes('class="katex-error"')) return html;
    return retry.replace(/(<annotation encoding="application\/x-tex">)[\s\S]*?(?=<\/annotation>)/,
        (_, opening) => opening + markdown.utils.escapeHtml(source));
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

// Some course handouts use literal sup/sub tags for indices inside Markdown emphasis.
markdown.inline.ruler.before("escape", "formalith_index", function (state, silent) {
    const start = state.pos;
    if (state.src[start] !== "<" && state.src[start] !== "_") return false;
    const input = state.src.slice(start, Math.min(start + 80, state.posMax));
    const match = /^(_?)<(su[bp])>([^<>\r\n]{1,64})<\/\2>\1/.exec(input);
    if (!match) return false;
    if (!silent) {
        const [, , tag, value] = match;
        state.push(tag + "_open", tag, 1);
        state.push("text", "", 0).content = value;
        state.push(tag + "_close", tag, -1);
    }
    state.pos += match[0].length;
    return true;
});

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
    // In a Markdown function signature, \[a,b\] → uses escaped brackets for a closed domain.
    if (open === "\\[" && /^\s*[-−+]?(?:\d+(?:\.\d+)?|[a-z])\s*,\s*[-−+]?(?:\d+(?:\.\d+)?|[a-z])\s*$/iu.test(source) &&
        /^\s*(?:→|↦|->)/u.test(state.src.slice(end + close.length))) return false;
    if (!source.trim() || (open === "$" && (/^\s|\s$|\n/.test(source) || /\d/.test(state.src[end + 1] || "")))) return false;
    if (!silent) {
        const token = state.push("formalith_math", "", 0);
        token.content = source;
        token.meta = { display, start: contentStart, end };
    }
    state.pos = end + close.length;
    return true;
});

// Markdown splits table rows before it parses inline math. Protect just the
// bars inside formulas so a norm or conditional probability stays in one cell.
markdown.core.ruler.after("block", "formalith_math_columns", state => {
    if (state.inlineMode || !state.src.includes("|")) return;
    const lines = state.src.split("\n");
    let changed = false;
    for (const block of state.tokens) {
        if (!block.map || !["table_open", "paragraph_open"].includes(block.type)) continue;
        const [first, end] = block.map;
        // A bar in the header itself can prevent table recognition on the first pass.
        if (block.type === "paragraph_open" &&
            (first + 1 >= end || !/^\s*\|?\s*(?::?-+:?\s*\|\s*)+(?::?-+:?\s*)?$/.test(lines[first + 1]))) continue;
        for (let i = first; i < end; ++i) {
            const line = lines[i];
            if (!line.includes("|") || !/[$\\]/.test(line)) continue;
            const parts = [];
            state.md.inline.parse(line, state.md, state.env, parts);
            let output = line;
            for (const token of parts.reverse()) {
                if (token.type !== "formalith_math" || !token.content.includes("|")) continue;
                const {start, end} = token.meta;
                output = output.slice(0, start) + token.content.replaceAll("|", "\\|") + output.slice(end);
            }
            if (line !== output) { lines[i] = output; changed = true; }
        }
    }
    if (changed) {
        state.tokens.length = 0;
        state.md.block.parse(lines.join("\n"), state.md, state.env, state.tokens);
    }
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
    while (last < end) {
        const text = state.src.slice(last === line ? first + 2 : state.bMarks[last], state.eMarks[last]).trimEnd();
        if (text.endsWith(close)) break;
        // Recover a standalone mismatched closer before it eats later prose.
        if (last > line && text.trimStart() === (close === "$$" ? "\\]" : "$$")) break;
        last++;
    }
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

const statementName = /^(Theorem|Proposition|Lemma|Corollary|Definition|Example|Remark|Warning|Assumption|Observation|Proof|Question|Solution|Notation|Check yourself|Takeaway|Key observation|Key idea|Why it works)(?:\s+\d+(?:\.\d+)*)?[.:](?=\s|$)/;

function styleStatement(paragraph, role) {
    const first = paragraph.firstChild;
    const lead = first?.nodeType === Node.TEXT_NODE ? first : first?.matches?.("strong, em") ? first.firstChild : null;
    const match = lead?.nodeValue?.match(statementName);
    if (!role && !match) return;
    const kind = match?.[1] || role;
    paragraph.classList.add("statement", kind.replaceAll(" ", "-"));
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
    if (text.startsWith("> **Arithmetic check**")) {
        body.querySelector(":scope > blockquote")?.classList.add("arithmetic-check");
    }
    keepPunctuationWithMath(body);
    return body;
}

function lessonOutline(section, source, jump) {
    if (!source || source.length < 1100) return;
    const headings = [...section.querySelectorAll(".prose > :is(h1,h2,h3)")];
    if (headings.length < 3) return;
    const contents = document.createElement("details");
    contents.className = "lesson-outline";
    const summary = document.createElement("summary");
    summary.textContent = "In this reply · " + headings.length + " sections";
    contents.append(summary);
    for (const heading of headings) {
        const link = document.createElement("button");
        link.type = "button";
        const copy = heading.cloneNode(true);
        copy.querySelectorAll(".marker, .citation-status").forEach(item => item.remove());
        copy.querySelectorAll("a,button").forEach(item => item.replaceWith(...item.childNodes));
        link.append(...copy.childNodes);
        link.addEventListener("click", event => {
            event.stopPropagation();
            jump(heading);
        });
        contents.append(link);
    }
    section.prepend(contents);
}

function passageText(fragment, preserveDisplay = false) {
    fragment.querySelectorAll(".marker, .citation-status, .pan-note, .lesson-outline, .directions").forEach(item => item.remove());
    for (const node of fragment.querySelectorAll(".katex")) {
        const formula = node.querySelector("annotation")?.textContent;
        if (formula) {
            const display = preserveDisplay && node.closest(".katex-display");
            node.replaceWith(display ? "$$\n" + formula.trim() + "\n$$" : "$" + formula.trim() + "$");
        }
        else node.querySelector(".katex-mathml")?.remove();
    }
    for (const p of fragment.querySelectorAll("p,li,br,div,h1,h2,h3,tr")) p.after("\n");
    return fragment.textContent.trim();
}
