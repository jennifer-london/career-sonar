# career-sonar

career-sonar is a passive job-scanning tool that runs on a schedule, queries
job boards for supply chain, demand planning, S&OP, and operations leadership roles
matching a configured profile, scores each result against your criteria, and writes a
structured report you can review at your convenience — without manual searching.

## Prerequisites

- [Claude CLI](https://docs.anthropic.com/claude/docs/cli) — used to run the
  agent logic
- Python 3.10 or later — required for any helper scripts in `lib/`

## Setup

1. Clone the repository:
   ```sh
   git clone https://github.com/jennifer-london/career-sonar.git ~/career-sonar
   cd ~/career-sonar
   ```

2. Configure your profile:
   ```sh
   # Edit config/profile.yaml with your target roles, locations, and criteria
   # Optionally drop your LinkedIn PDF export at config/linkedin_profile.pdf (gitignored)
   ```

3. Prepare runtime directories:
   ```sh
   ./bootstrap.sh
   ```

4. Make the run script executable (already set, but verify):
   ```sh
   chmod +x run.sh
   ```

## Usage

### Manual run

```sh
./run.sh
```

Output is written to `output/report.json`. The previous report is archived to
`archive/` with a timestamp before each run.

### Scheduled run (macOS launchd)

Install the included plist to run automatically every Monday and Thursday at
06:00:

```sh
cp career-sonar.plist ~/Library/LaunchAgents/com.londonlab.career-sonar.plist
launchctl load ~/Library/LaunchAgents/com.londonlab.career-sonar.plist
```

To unload:
```sh
launchctl unload ~/Library/LaunchAgents/com.londonlab.career-sonar.plist
```

To trigger manually via launchd:
```sh
launchctl start com.londonlab.career-sonar
```

Logs are written to `/tmp/career-sonar-stdout.log` and
`/tmp/career-sonar-stderr.log`.

### Reviewing output

Open `output/report.json` in any JSON viewer, or pipe it through `jq`:

```sh
jq '.' output/report.json
```

Previous runs are preserved in `archive/` as `report_<timestamp>.json`.

## File layout

```
career-sonar/
├── config/          # Profile and configuration YAML/JSON files
├── prompts/         # Prompt templates used by the agent
├── lib/             # Python helper modules
├── output/          # Latest report output (gitignored)
├── archive/         # Timestamped previous reports (gitignored)
├── logs/            # Runtime logs (gitignored)
├── run.sh           # Entry point — run this to execute the agent
├── career-sonar.plist  # macOS launchd schedule config
└── README.md
```
