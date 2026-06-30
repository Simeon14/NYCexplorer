#!/usr/bin/env bash
# Regenerate App/NYCExplorer.xcodeproj from App/project.yml.
# Uses an installed `xcodegen` if present, otherwise downloads the prebuilt binary.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT/App"

if command -v xcodegen >/dev/null 2>&1; then
    XG="xcodegen"
else
    echo "xcodegen not found — downloading the prebuilt artifactbundle…"
    TMP="$(mktemp -d)"
    curl -fsSL -o "$TMP/xcodegen.zip" \
        "https://github.com/yonaskolb/XcodeGen/releases/latest/download/xcodegen.artifactbundle.zip"
    unzip -oq "$TMP/xcodegen.zip" -d "$TMP"
    XG="$(find "$TMP" -path '*xcodegen.artifactbundle*' -name xcodegen -type f | head -1)"
    chmod +x "$XG"
fi

"$XG" generate --spec project.yml
echo "Generated App/NYCExplorer.xcodeproj"
