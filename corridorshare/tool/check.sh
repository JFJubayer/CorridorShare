#!/usr/bin/env bash
# Runs the same checks as CI: static analysis, tests, Cloud Functions build.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$PROJECT_DIR"

if ! command -v flutter >/dev/null 2>&1; then
  echo "flutter not found on PATH. Install Flutter 3.44.6 (see README.md)." >&2
  exit 1
fi

if [ ! -f .env ]; then
  echo "No .env found; creating one from .env.example (uploads stay disabled until you fill it in)."
  cp .env.example .env
fi

echo "=== 1. Flutter analyze ==="
flutter analyze

echo "=== 2. Flutter tests ==="
flutter test

echo "=== 3. Cloud Functions TypeScript build ==="
cd "$PROJECT_DIR/functions"
if [ ! -d node_modules ]; then
  npm ci
fi
npm run build

echo "=== ALL CHECKS PASSED ==="
