#!/usr/bin/env bash
# Moves this repository, every package of it at once, to another commit of its parent, CraftBridge, or releases
# the pin as it stands:
#
#   tool/update.sh <craftbridge-commit>
#   tool/update.sh --release <version> [--maven <central-or-url>] [--swift <swift-package-url>]
#
# The command is one definition, `dart run craft_gate:update`; this script only calls it from the repository's
# root.
set -euo pipefail
cd "$(dirname "$0")/.."
exec dart run craft_gate:update "$@"
