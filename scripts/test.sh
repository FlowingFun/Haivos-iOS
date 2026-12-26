#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc Haivos/Core/Service.swift Haivos/Core/Transcript.swift scripts/Tests.swift -o build/tests
build/tests
