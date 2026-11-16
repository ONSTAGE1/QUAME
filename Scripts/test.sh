#!/bin/bash
# Runs the QuameKit unit tests (catalogue, file detection, import).
set -euo pipefail
cd "$(dirname "$0")/.."
swift test --package-path Packages/QuameKit
