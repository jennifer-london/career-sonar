#!/usr/bin/env bash
# Career radar orchestration script.
# Modes: default (full scan), --quick, --dry-run, --validate

# Resolve repo root regardless of where script is invoked from
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

# Strict mode — individual scan failures are handled explicitly below
set -euo pipefail

# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------
OUTPUT_DIR="output"
ARCHIVE_DIR="archive"
LOGS_DIR="logs"
SCAN_TIMEOUT=600    # 10 minutes per scan
TOTAL_TIMEOUT=1800  # 30 minutes total

# macOS-compatible timestamp using python3
_timestamp() {
    python3 -c "from datetime import datetime; print(datetime.now().strftime('%Y%m%d_%H%M%S'))"
}

_date_only() {
    python3 -c "from datetime import datetime; print(datetime.now().strftime('%Y%m%d'))"
}

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
MODE="default"
case "${1:-}" in
    --quick)    MODE="quick" ;;
    --dry-run)  MODE="dry-run" ;;
    --validate) MODE="validate" ;;
    "")         MODE="default" ;;
    *)
        echo "Usage: $0 [--quick|--dry-run|--validate]" >&2
        exit 1
        ;;
esac

# ---------------------------------------------------------------------------
# Directory setup
# ---------------------------------------------------------------------------
mkdir -p "$OUTPUT_DIR" "$ARCHIVE_DIR" "$LOGS_DIR"

# ---------------------------------------------------------------------------
# Logging setup — tee to log file except in dry-run/validate modes
# ---------------------------------------------------------------------------
RUN_TS="$(_timestamp)"
LOG_FILE="${LOGS_DIR}/run_${RUN_TS}.log"

if [[ "$MODE" != "dry-run" && "$MODE" != "validate" ]]; then
    exec > >(tee -a "$LOG_FILE") 2>&1
fi

# ---------------------------------------------------------------------------
# Temp file management
# ---------------------------------------------------------------------------
TMP_SCAN="/tmp/career-sonar-scan-$$.md"
TMP_RECRUITER="/tmp/career-sonar-recruiter-$$.md"
TMP_SIGNAL="/tmp/career-sonar-signal-$$.md"
TMP_SCAN_OUT="/tmp/career-sonar-scan-out-$$.txt"
TMP_RECRUITER_OUT="/tmp/career-sonar-recruiter-out-$$.txt"
TMP_SIGNAL_OUT="/tmp/career-sonar-signal-out-$$.txt"

cleanup() {
    rm -f "$TMP_SCAN" "$TMP_RECRUITER" "$TMP_SIGNAL" \
          "$TMP_SCAN_OUT" "$TMP_RECRUITER_OUT" "$TMP_SIGNAL_OUT"
}
trap cleanup EXIT

# ---------------------------------------------------------------------------
# Prerequisite checks (skipped in validate mode; claude check skipped in dry-run)
# ---------------------------------------------------------------------------
_check_prerequisites() {
    if ! command -v python3 &>/dev/null; then
        echo "ERROR: python3 not found in PATH" >&2
        exit 1
    fi

    if [[ "$MODE" != "dry-run" && "$MODE" != "validate" ]]; then
        if ! command -v claude &>/dev/null; then
            echo "ERROR: claude CLI not found in PATH" >&2
            exit 1
        fi
    fi

    if [[ "$MODE" != "validate" ]]; then
        if [[ ! -f "config/profile.yaml" ]]; then
            echo "ERROR: config/profile.yaml not found" >&2
            exit 1
        fi
        if [[ ! -f "config/sources.yaml" ]]; then
            echo "ERROR: config/sources.yaml not found" >&2
            exit 1
        fi
    fi
}

_check_prerequisites

# ---------------------------------------------------------------------------
# --validate mode
# ---------------------------------------------------------------------------
if [[ "$MODE" == "validate" ]]; then
    if [[ ! -f "${OUTPUT_DIR}/report.json" ]]; then
        echo "ERROR: ${OUTPUT_DIR}/report.json not found" >&2
        exit 1
    fi
    if python3 lib/validate.py "${OUTPUT_DIR}/report.json"; then
        echo "VALID: ${OUTPUT_DIR}/report.json passed validation"
        exit 0
    else
        echo "INVALID: ${OUTPUT_DIR}/report.json failed validation" >&2
        exit 1
    fi
fi

# ---------------------------------------------------------------------------
# Archive previous report
# ---------------------------------------------------------------------------
ARCHIVE_PATH=""
if [[ -f "${OUTPUT_DIR}/report.json" ]]; then
    ARCHIVE_TS="$(_timestamp)"
    ARCHIVE_PATH="${ARCHIVE_DIR}/report_${ARCHIVE_TS}.json"
    cp "${OUTPUT_DIR}/report.json" "$ARCHIVE_PATH"
    echo "Archived previous report to ${ARCHIVE_PATH}"
fi

# ---------------------------------------------------------------------------
# Render prompts
# ---------------------------------------------------------------------------
_render_prompt() {
    local template="$1"
    local prompt_type="$2"
    local out_file="$3"
    python3 -c "
from lib.render import render
render('${template}', '${prompt_type}', '${out_file}')
"
}

echo "Rendering prompts..."
_render_prompt "scan" "scan" "$TMP_SCAN"

if [[ "$MODE" == "default" ]]; then
    _render_prompt "recruiter-scan" "recruiter" "$TMP_RECRUITER"
    _render_prompt "signal-scan" "signal" "$TMP_SIGNAL"
fi

# ---------------------------------------------------------------------------
# --dry-run mode — print prompts and exit
# ---------------------------------------------------------------------------
if [[ "$MODE" == "dry-run" ]]; then
    echo "=== scan.md ==="
    cat "$TMP_SCAN"
    if [[ -f "$TMP_RECRUITER" ]]; then
        echo ""
        echo "=== recruiter-scan.md ==="
        cat "$TMP_RECRUITER"
    fi
    if [[ -f "$TMP_SIGNAL" ]]; then
        echo ""
        echo "=== signal-scan.md ==="
        cat "$TMP_SIGNAL"
    fi
    exit 0
fi

# ---------------------------------------------------------------------------
# Scan execution helpers
# ---------------------------------------------------------------------------
START_TIME="$SECONDS"
RAW_LOG="${LOGS_DIR}/raw_scan_$(_date_only).txt"

# Run a single scan with timeout. Returns 0 on success, 1 on failure.
# Output is written to $out_file; also appended to raw log.
_run_scan() {
    local label="$1"
    local prompt_file="$2"
    local out_file="$3"

    local elapsed=$(( SECONDS - START_TIME ))
    if (( elapsed >= TOTAL_TIMEOUT )); then
        echo "WARN: total timeout reached; skipping ${label} scan"
        return 1
    fi

    echo "Running ${label} scan..."

    # Run claude with timeout; capture exit code without aborting script
    local exit_code=0
    timeout "$SCAN_TIMEOUT" claude \
        --allowedTools 'WebSearch,WebFetch' \
        --max-turns 25 \
        -p "$(cat "$prompt_file")" \
        > "$out_file" 2>&1 || exit_code=$?

    if (( exit_code == 124 )); then
        echo "WARN: ${label} scan timed out after ${SCAN_TIMEOUT}s" | tee -a "$RAW_LOG"
        return 1
    elif (( exit_code != 0 )); then
        echo "WARN: ${label} scan exited with code ${exit_code}" | tee -a "$RAW_LOG"
        cat "$out_file" | tee -a "$RAW_LOG" || true
        return 1
    fi

    cat "$out_file" >> "$RAW_LOG"
    return 0
}

# ---------------------------------------------------------------------------
# Run scans
# ---------------------------------------------------------------------------
SCAN_SUCCESS=0
RECRUITER_SUCCESS=0
SIGNAL_SUCCESS=0

_run_scan "opportunity" "$TMP_SCAN" "$TMP_SCAN_OUT" && SCAN_SUCCESS=1 || true

if [[ "$MODE" == "default" ]]; then
    _run_scan "recruiter" "$TMP_RECRUITER" "$TMP_RECRUITER_OUT" && RECRUITER_SUCCESS=1 || true
    _run_scan "signal" "$TMP_SIGNAL" "$TMP_SIGNAL_OUT" && SIGNAL_SUCCESS=1 || true
fi

# ---------------------------------------------------------------------------
# Merge partials
# ---------------------------------------------------------------------------
echo "Merging scan results..."

PYTHON_EXTRACT_MERGE="
import sys
import json
sys.path.insert(0, '.')
from lib.writer import extract_json, merge_reports, write_report, write_summary

partials = []
scan_files = sys.argv[1:]
for path in scan_files:
    try:
        with open(path, 'r') as fh:
            content = fh.read()
        extracted = extract_json(content)
        if extracted is not None:
            partials.append(extracted)
    except OSError:
        pass

report = merge_reports(partials)
print(json.dumps(report))
"

# Build list of output files that exist
PARTIAL_FILES=()
if [[ "$SCAN_SUCCESS" -eq 1 && -f "$TMP_SCAN_OUT" ]]; then
    PARTIAL_FILES+=("$TMP_SCAN_OUT")
fi
if [[ "$MODE" == "default" ]]; then
    if [[ "$RECRUITER_SUCCESS" -eq 1 && -f "$TMP_RECRUITER_OUT" ]]; then
        PARTIAL_FILES+=("$TMP_RECRUITER_OUT")
    fi
    if [[ "$SIGNAL_SUCCESS" -eq 1 && -f "$TMP_SIGNAL_OUT" ]]; then
        PARTIAL_FILES+=("$TMP_SIGNAL_OUT")
    fi
fi

TOTAL_SCANS=1
if [[ "$MODE" == "default" ]]; then
    TOTAL_SCANS=3
fi
SUCCESSFUL_SCANS=$(( SCAN_SUCCESS + RECRUITER_SUCCESS + SIGNAL_SUCCESS ))

if [[ "$SUCCESSFUL_SCANS" -eq 0 ]]; then
    echo "ERROR: all ${TOTAL_SCANS} scans failed; no data to report" >&2
    # Write error report
    python3 -c "
import json
from datetime import datetime, timezone
report = {
    'generated_at': datetime.now(timezone.utc).isoformat(),
    'scan_type': 'full',
    'opportunities': [],
    'companies_to_watch': [],
    'recruiters': [],
    'face_time': [],
    'market_intel': {'hot_sectors': [], 'salary_trends': '', 'demand_signals': ''},
    'error': 'All scans failed — zero successful results'
}
with open('${OUTPUT_DIR}/report_invalid.json', 'w') as f:
    json.dump(report, f, indent=2)
"
    exit 1
fi

MERGED_JSON="$(python3 -c "$PYTHON_EXTRACT_MERGE" "${PARTIAL_FILES[@]}")"

# ---------------------------------------------------------------------------
# Write report (validate + persist)
# ---------------------------------------------------------------------------
echo "Writing report..."

python3 -c "
import sys
import json
sys.path.insert(0, '.')
from lib.writer import write_report

report = json.loads(sys.argv[1])
path = write_report(report, '${OUTPUT_DIR}')
print('Report written to', path)
" "$MERGED_JSON"

# ---------------------------------------------------------------------------
# Write summary
# ---------------------------------------------------------------------------
echo "Writing summary..."

python3 -c "
import sys
import json
sys.path.insert(0, '.')
from lib.writer import write_summary

report = json.loads(sys.argv[1])
path = write_summary(report, '${OUTPUT_DIR}')
print('Summary written to', path)
" "$MERGED_JSON"

# ---------------------------------------------------------------------------
# Diff against most recent archive
# ---------------------------------------------------------------------------
if [[ -n "$ARCHIVE_PATH" && -f "$ARCHIVE_PATH" ]]; then
    echo "Computing diff against previous report..."
    DIFF_OUTPUT="$(python3 lib/diff.py "$ARCHIVE_PATH" "${OUTPUT_DIR}/report.json" 2>&1 || true)"
    if [[ -n "$DIFF_OUTPUT" ]]; then
        # Append diff as Markdown to summary
        python3 -c "
import sys
sys.path.insert(0, '.')
from lib.diff import diff_reports, format_diff_markdown

try:
    diff = diff_reports(sys.argv[1], sys.argv[2])
    md = format_diff_markdown(diff)
    with open('${OUTPUT_DIR}/summary.md', 'a') as f:
        f.write('\n\n' + md + '\n')
except Exception as e:
    print('WARN: diff append failed:', e, file=sys.stderr)
" "$ARCHIVE_PATH" "${OUTPUT_DIR}/report.json" || true
        echo "$DIFF_OUTPUT"
    fi
fi

# ---------------------------------------------------------------------------
# Print summary
# ---------------------------------------------------------------------------
echo ""
echo "=== Career Radar Summary ==="
if [[ -f "${OUTPUT_DIR}/summary.md" ]]; then
    cat "${OUTPUT_DIR}/summary.md"
fi

echo ""
echo "Done. ${SUCCESSFUL_SCANS}/${TOTAL_SCANS} scans succeeded."
if [[ "$MODE" == "default" && "$SUCCESSFUL_SCANS" -lt "$TOTAL_SCANS" ]]; then
    echo "WARN: $(( TOTAL_SCANS - SUCCESSFUL_SCANS )) scan(s) failed; results may be incomplete."
fi
echo "Report: ${OUTPUT_DIR}/report.json"
echo "Log:    ${LOG_FILE}"
