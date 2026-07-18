# Career Sonar — CLAUDE.md

Project-level context for Claude Code. Read this at the start of every interactive session.

---

## Slash Commands

Six commands are available from `.claude/commands/`. Type the command name (without `.md`) to invoke.

| Command | Description |
|---------|-------------|
| `/scan` | Full career surveillance scan — 10-15 job board searches, 3-5 recruiter searches, 5-8 signal searches. Produces `output/report.json` and `output/summary.md`. |
| `/quick` | Opportunities-only scan — 6-8 job board searches, no recruiters or signals. `scan_type: "opportunities"`. Target: under 5 minutes. |
| `/recruiters` | Recruiter-focused scan — searches for executive search firms and networking events. Updates `recruiters` and `face_time` sections. |
| `/signals` | Market signals scan — funding rounds, CxO appointments, conferences. Updates `companies_to_watch`, `face_time`, and `market_intel`. |
| `/review` | No web search. Reads existing `output/report.json` and `output/summary.md`, presents findings as a Monday morning briefing. |
| `/diff` | Runs diff engine against most recent archive, presents changes since last scan. |

---

## LinkedIn Profile Integration

The user's LinkedIn profile PDF is the authoritative source for career history context.

**Path**: `config/linkedin_profile.pdf`
**Purpose**: Full name, contact info, career history (titles, companies, dates), education, and skills.
The PDF is richer than `profile.yaml` — it contains narrative descriptions of each role and is
the primary input for fit scoring, search calibration, and recruiter outreach drafting.

**Note**: `config/linkedin_profile.pdf` is gitignored (personal data) and not committed to the repo.
The user provides this file on disk. Commands read it at runtime.

### How scan commands read the PDF

Each scan command (`/scan`, `/quick`, `/recruiters`, `/signals`, `/review`) reads the PDF at the
start of execution using this pattern:

1. **Primary**: Read `config/linkedin_profile.pdf` using the native Read tool (Claude Code reads PDFs natively).
2. **Fallback**: If the PDF is missing or unreadable, read `career_history_summary` from `config/profile.yaml`:
   ```bash
   python3 -c "import yaml; d=yaml.safe_load(open('config/profile.yaml')); print(d.get('career_history_summary',''))"
   ```

### Fallback behavior

If the PDF is absent, commands fall back to `career_history_summary` in `config/profile.yaml`.
This field contains a plain-text summary of career history sufficient for fit scoring.
Commands must not crash if the PDF is missing — empty context is better than a stopped scan.

---

## Config Files

**`config/profile.yaml`** — Who we are and what we're looking for.

Key fields:
- `name`, `current_role`, `current_company`, `years_experience`, `years_management`
- `location` — city, state, metro, open_to_remote, open_to_relocation
- `compensation` — no hard floor (`hard_floor: false`); soft target band ~$120k–$175k+ USD. The goal is to maximize comp, not gate on title — do not skip roles on pay alone.
- `target_roles` — list of role titles in priority order
- `differentiators` — what makes this candidate distinctive
- `keywords_positive` — signals that increase fit score
- `keywords_negative` — signals that decrease fit score or trigger skip

**`config/sources.yaml`** — Where to search and what queries to run.

Key sections:
- `job_boards` — boards and queries for opportunity searching
- `signal_sources` — funding, CxO, and industry news queries
- `recruiter_sources` — executive search firm queries
- `event_sources` — conference and networking event queries

Load these in Python with:

```python
from lib.config import load_profile, load_sources
profile = load_profile()
sources = load_sources()
```

---

## Helper Scripts

All scripts are in `lib/` and callable via `python3 lib/<script>.py`.

### `lib/archive.py`

```bash
python3 lib/archive.py
```

Copies `output/report.json` → `archive/report_YYYYMMDD_HHMMSS.json`. No-op if source doesn't exist. Always exits 0.

### `lib/write_report.py`

```bash
# From stdin:
echo '{"generated_at": "...", ...}' | python3 lib/write_report.py

# From file:
python3 lib/write_report.py --file /tmp/report.json
```

Validates and writes to `output/report.json`. Exit 0 if valid, exit 1 with validation errors on stderr.

### `lib/write_summary.py`

```bash
python3 lib/write_summary.py output/report.json
# Default path: output/report.json
python3 lib/write_summary.py
```

Reads the report, writes `output/summary.md`, and prints the summary to stdout. Exit 0 on success, exit 1 on error.

### `lib/validate.py`

```bash
python3 lib/validate.py output/report.json
```

Validates report structure and types. Exit 0 if valid, exit 1 with errors on stderr.

### `lib/diff.py`

```bash
# Zero-arg mode — auto-finds most recent archive:
python3 lib/diff.py

# Explicit paths:
python3 lib/diff.py archive/report_20260520_100000.json output/report.json
```

Diffs two reports and prints a text summary. Exit 0 if diff produced, exit 1 if no archive exists.

---

## Typical Workflow

**Full weekly scan**:
```bash
mkdir -p output archive
python3 lib/archive.py
# ... Claude runs web searches and builds JSON ...
echo '<json>' | python3 lib/write_report.py
python3 lib/validate.py output/report.json
python3 lib/write_summary.py output/report.json
python3 lib/diff.py
```

**Review without searching**:
```bash
cat output/summary.md
```
Or use `/review`.

**Show what changed**:
```bash
python3 lib/diff.py
```
Or use `/diff`.

---

## JSON Schema

The complete schema for `output/report.json`:

```json
{
  "$schema": "http://json-schema.org/draft-07/schema#",
  "title": "CareerRadarReport",
  "type": "object",
  "required": [
    "generated_at",
    "scan_type",
    "opportunities",
    "companies_to_watch",
    "recruiters",
    "face_time",
    "market_intel"
  ],
  "properties": {
    "generated_at": {
      "type": "string",
      "description": "ISO 8601 timestamp"
    },
    "scan_type": {
      "type": "string",
      "enum": ["full", "opportunities", "recruiters", "signals"]
    },
    "opportunities": {
      "type": "array",
      "items": {
        "type": "object",
        "required": ["company", "role", "url", "location", "fit_score", "fit_rationale", "source"],
        "properties": {
          "company": {"type": "string"},
          "role": {"type": "string"},
          "url": {"type": "string"},
          "location": {"type": "string"},
          "fit_score": {"type": "integer", "minimum": 1, "maximum": 10},
          "fit_rationale": {"type": "string"},
          "source": {"type": "string"},
          "comp_estimate": {"type": "string"},
          "posted_date": {"type": "string"},
          "flags": {"type": "array", "items": {"type": "string"}}
        }
      }
    },
    "companies_to_watch": {
      "type": "array",
      "items": {
        "type": "object",
        "required": ["company", "why", "action"],
        "properties": {
          "company": {"type": "string"},
          "why": {"type": "string"},
          "action": {"type": "string"},
          "url": {"type": "string"}
        }
      }
    },
    "recruiters": {
      "type": "array",
      "items": {
        "type": "object",
        "required": ["name", "specialty", "approach"],
        "properties": {
          "name": {"type": "string"},
          "firm": {"type": "string"},
          "specialty": {"type": "string"},
          "approach": {"type": "string"},
          "url": {"type": "string"}
        }
      }
    },
    "face_time": {
      "type": "array",
      "items": {
        "type": "object",
        "required": ["event", "date", "location", "why", "action"],
        "properties": {
          "event": {"type": "string"},
          "date": {"type": "string"},
          "location": {"type": "string"},
          "why": {"type": "string"},
          "action": {"type": "string"},
          "url": {"type": "string"}
        }
      }
    },
    "market_intel": {
      "type": "object",
      "required": ["hot_sectors", "salary_trends", "demand_signals"],
      "properties": {
        "hot_sectors": {"type": "array", "items": {"type": "string"}},
        "salary_trends": {"type": "string"},
        "demand_signals": {"type": "string"}
      }
    }
  }
}
```

---

## Output Directory Layout

```
output/
  report.json      — latest scan results
  summary.md       — human-readable summary
archive/
  report_YYYYMMDD_HHMMSS.json   — timestamped copies of past reports
logs/              — runner logs (when using run.sh)
```
