#!/usr/bin/env bash
# Moves this repository to another commit of its parent, CraftBridge:
#
#   tool/update.sh <craftbridge-commit> [--dartcraft <dartcraft-commit>]
#
# The command is one definition, `dart run craft_gate:update`, which every Craft Dart repository runs; this
# script only calls it from the repository's root.
set -euo pipefail
cd "$(dirname "$0")/.."
exec dart run craft_gate:update "$@"
