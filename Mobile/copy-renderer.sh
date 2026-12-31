#!/bin/bash
set -euo pipefail

modules="${FORMALITH_NODE_MODULES:-$SRCROOT/../node_modules}"
katex="$modules/katex/dist"
markdown="$modules/markdown-it/dist"
target="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/Math"

if [[ ! -f "$katex/katex.min.js" || ! -f "$markdown/markdown-it.min.js" ]]; then
    echo "error: Offline renderer missing. Run npm ci at the repository root." >&2
    exit 1
fi

mkdir -p "$target/fonts"
cp "$SRCROOT/../Resources/Examples/Orbit.pdf" "$target/../Orbit.pdf"
cp "$SRCROOT/../Resources/Assets.xcassets/AppIcon.appiconset/Formalith.png" "$target/../FormalithMark.png"
cp "$SRCROOT/Resources/reader.html" "$SRCROOT/Resources/reader.js" "$target/"
cp "$SRCROOT/../Resources/Math/"{citations.js,typeset.js,reading.css} "$target/"
cp "$katex/katex.min.js" "$katex/katex.min.css" "$target/"
for font in "$katex"/fonts/*.woff2; do
    cp "$font" "$target/fonts/"
done
cp "$markdown/markdown-it.min.js" "$target/"
cp "$modules/katex/LICENSE" "$target/KaTeX-LICENSE"
cp "$modules/markdown-it/LICENSE" "$target/markdown-it-LICENSE"
