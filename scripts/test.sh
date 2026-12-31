#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc Haivos/Core/Service.swift Haivos/Core/Transcript.swift Haivos/Core/ToolOperation.swift Haivos/Core/ReplyBlock.swift Haivos/Core/AnswerWidget.swift Haivos/Core/AnswerSources.swift scripts/Tests.swift -o build/tests
build/tests
swiftc -D DEBUG Haivos/Core/*.swift scripts/FlowTests.swift -o build/flow-tests
build/flow-tests
