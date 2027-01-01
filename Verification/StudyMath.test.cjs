const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const assets = path.resolve(process.env.FORMALITH_MATH || "dist/Formalith.app/Contents/Resources/Math");
const source = fs.readFileSync("Resources/Math/typeset.js", "utf8");
const renderer = vm.runInNewContext(source + "\nmarkdown", {
    window: {markdownit: require(path.join(assets, "markdown-it.min.js"))},
    katex: require(path.join(assets, "katex.min.js"))
});

function render(text) {
    const html = renderer.render(text);
    assert.doesNotMatch(html, /katex-error|color:#cc0000/);
    return html;
}

test("a mismatched display ending cannot consume the next paragraph or equation", () => {
    for (const [open, close] of [["$$", "\\]"], ["\\[", "$$"], ["$$", "$$"], ["\\[", "\\]"]]) {
        const html = render([open, "x^2+y^2", close, "Set $x=0$. [[R1]]", "", "$$", "y^2", "$$"].join("\n"));
        assert.equal(html.match(/class="katex-display"/g)?.length, 2);
        assert.match(html, /<p>Set <span class="math-inline">/);
        assert.match(html, /\[\[R1\]\]<\/p>/);
    }
});

test("pipes in norms, conditions and arrays belong to the formula, even in the header", () => {
    const row = [
        "| Vector | Length $|v|$ | Direction |",
        "| --- | :---: | ---: |",
        "| $v$ | $|v|$ | Same |",
        "| $2v$ | $2|v|$ | Same |",
        "| $-v$ | $\\|v\\|$ | Opposite |",
        "| $P$ | \\(P(A|B)\\) | Conditional |",
        "| x | $\\begin{array}{c|c}a&b\\end{array}$ | Split |"
    ].join("\n");
    const html = render(row);
    assert.equal(html.match(/<td(?:>| )/g)?.length, 15);
    assert.equal(html.match(/<th(?:>| )/g)?.length, 3);
    assert.match(html, /<td[^>]*>Opposite<\/td>/);
    for (const exact of ["|v|", "2|v|", "\\|v\\|", "P(A|B)", "{c|c}"]) assert.ok(html.includes(exact), exact);
});

test("numbered rows retain both labels, a nearby page key and the original copyable TeX", () => {
    for (const [environment, left] of [["aligned", "x&"], ["gathered", "x"]]) {
        const source = [
            "\\begin{" + environment + "}", left + "=1 \\tag{a}\\\\", left + "=2 \\tag{b}", "\\end{" + environment + "}"
        ].join("\n");
        const html = render("$$\n" + source + "\n$$\nCompare the two rows. [[R2]]");
        assert.equal(html.match(/class="katex-display"/g)?.length, 1);
        assert.ok(html.includes(source.replaceAll("&", "&amp;")));
        const visible = html.split('class="katex-html"').at(-1).replace(/<[^>]+>/g, "");
        assert.match(visible, /\(a\).*\(b\)/s);
        assert.match(html, /\[\[R2\]\]/);
    }
});

test("a boxed conclusion in an aligned proof keeps its expressions and original marker", () => {
    const source = "\\begin{aligned}u&=2t,\\\\\\boxed{u^2&=4t^2.}\\end{aligned}";
    const html = render("$$\n" + source + "\n$$");
    assert.match(html, /\\boxed\{u\^2&amp;=4t\^2\.\}/);
    assert.match(html, /<menclose notation="box">/);
});

test("a layout fallback cannot reinterpret other TeX or create active markup", () => {
    const loose = "\\begin{aligned}x &= 2 \\\\ \\boxed{x&<3} \\notACommand\\end{aligned}";
    assert.match(renderer.render("$$" + loose + "$$"), /katex-error|color:#cc0000/);
    assert.match(renderer.render("$$\\tag{p}\\tag{q}$$"), /katex-error/);
    const dangerous = "\\begin{aligned} a&=2\\tag{1}\\\\ x&<script>\\tag{2}\\end{aligned}";
    const safe = render("$$\n" + dangerous + "\n$$");
    assert.doesNotMatch(safe, /<script>/);
    assert.match(safe, /&lt;script&gt;/);
});

test("prose, code and ordinary Markdown tables keep their bars", () => {
    assert.match(render("A | B\n--- | ---\nplain \\| bar | end"), /<td>plain \| bar<\/td>/);
    const table = "| a | b |\n|---|---|\n| $|v|$ | end |";
    assert.equal(render("```\n" + table + "\n```").trim(), "<pre><code>" + table + "\n</code></pre>");
    assert.match(render("A `$|v|$` and $|v|$ outside a table."), /<code>\$\|v\|\$<\/code>/);
});
