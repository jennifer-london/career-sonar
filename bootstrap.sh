#!/usr/bin/env bash
set -euo pipefail

# career-sonar bootstrap — prepare runtime directories.
# (This standalone copy has no shared-agent submodule; the career commands
#  in .claude/commands/ are self-contained.)

mkdir -p output archive logs

echo "bootstrap complete"
