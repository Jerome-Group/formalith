import hashlib
import json
import sys
from pathlib import Path

with open(sys.argv[1], encoding="utf-8") as receipt:
    evidence = json.load(receipt)
if "error" in evidence:
    raise SystemExit(evidence["error"])

checks = {
    "sourcePages": "2",
    "textSource": "Imported Markdown still resolves to its original text after sync",
    "practiceLink": "Current exercise and earlier version after a hint",
    "calculator": "Local interpretation, variable choice, expression and typeset result synced",
    "completion": "Seven local insertions, stale selection refused, notebook cell edited",
    "comparison": "Exact citation beside original or push and return",
    "mobileTurn": "Edited text, original passage, sketch and three directions reopened",
    "folderSync": "Reopened and merged, unrelated folder refused, disconnected",
    "ink": "One stroke reopened, two synced, stale edit blocked",
    "contrast": "Black on white export, white on dark preview",
    "nativePDFPage": "2",
    "sourceType": "Lecture",
    "offlineMath": "Adjustable math, scrollable equations, bundled fonts and citations",
    "annotationQuote": "An orbit has one point for each left coset of the stabilizer.",
    "disjointTag": "orbit",
    "cleanEntry": r"\documentclass[11pt,a4paper,oneside]{amsart}",
    "negativeControl": "Overlapping title edits surfaced two heads",
}
for key, expected in checks.items():
    if evidence.get(key) != expected:
        raise SystemExit(f"{key}: expected {expected!r}, saw {evidence.get(key)!r}")
paper = (Path(__file__).resolve().parents[1] / "Resources/Examples/Orbit.pdf").read_bytes()
if evidence.get("asset") != hashlib.sha256(paper).hexdigest() or int(evidence["assetBytes"]) != len(paper):
    raise SystemExit("The imported paper differs from the bundled Orbit.pdf.")
if int(evidence.get("annotationImageBytes", "0")) <= 0:
    raise SystemExit("The annotated PDF region image is missing.")
if "Revised proof" not in evidence["disjointNote"]:
    raise SystemExit("The disjoint merge dropped the revised proof.")
if evidence["resolvedTitle"] not in ("First title", "Second title") or int(evidence["historyCount"]) < 6:
    raise SystemExit("The resolved title or retained history is missing.")
print(json.dumps(evidence, indent=2, sort_keys=True))
