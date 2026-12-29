#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
swiftc Haivos/Core/ReplyRendering.swift scripts/renderers/main.swift -o "$out/render"
"$out/render" "$out"
node scripts/renderers/check.cjs "$out"
