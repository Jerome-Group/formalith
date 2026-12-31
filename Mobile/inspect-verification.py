import json
import sys

with open(sys.argv[1], encoding="utf-8") as receipt:
    evidence = json.load(receipt)
if "error" in evidence:
    raise SystemExit(evidence["error"])

checks = {
    "sourcePages": "2",
    "nativePDFPage": "2",
    "completion": "Seven local insertions, stale selection refused, notebook cell edited",
    "comparison": "Exact citation beside original or push and return",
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
if len(evidence.get("asset", "")) != 64 or int(evidence["assetBytes"]) <= 0:
    raise SystemExit("The PDF asset receipt is empty.")
if int(evidence.get("annotationImageBytes", "0")) <= 0:
    raise SystemExit("The annotated PDF region image is missing.")
if "Revised proof" not in evidence["disjointNote"]:
    raise SystemExit("The disjoint merge dropped the revised proof.")
if evidence["resolvedTitle"] not in ("First title", "Second title") or int(evidence["historyCount"]) < 6:
    raise SystemExit("The resolved title or retained history is missing.")
print(json.dumps(evidence, indent=2, sort_keys=True))
