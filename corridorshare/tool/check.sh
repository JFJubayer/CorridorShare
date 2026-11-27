#!/usr/bin/env bash
set -euo pipefail

# Ensure Flutter and Dart are in PATH
export PATH="/home/abir/development/flutter/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

echo "=== 1. Checking Flutter Analyze ==="
cd "$PROJECT_DIR"
flutter analyze --no-fatal-infos

echo "=== 2. Checking Flutter Tests ==="
flutter test

echo "=== 3. Checking Functions TypeScript Compilation ==="
cd "$PROJECT_DIR/functions"
npm run build

echo "=== ALL CHECKS PASSED ==="
