#!/usr/bin/env bash
set -euo pipefail
for file in server/*.js public/app.js; do node --check "$file"; done
