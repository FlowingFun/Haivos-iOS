#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -O Haivos/Core/Service.swift Haivos/Core/Transcript.swift Haivos/Core/ToolOperation.swift Haivos/Core/ReplyBlock.swift Haivos/Core/AnswerWidget.swift Haivos/Core/AnswerSources.swift scripts/Benchmark.swift -o build/benchmark
build/benchmark
