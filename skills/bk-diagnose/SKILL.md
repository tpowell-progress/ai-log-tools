---
name: bk-diagnose
description: >
  Diagnose Buildkite build failures using the Buildkite API. Fetches failed
  job logs, compares package/dependency versions across builds, and identifies
  root causes. Trigger: "diagnose buildkite", "bk-diagnose", "why did build fail",
  "compare buildkite builds", or when given a buildkite.com build URL.
---

# Buildkite Build Diagnostics

Diagnose Buildkite failures using the API. Never ask the user to paste logs —
fetch them directly.

## Log Fetching

**Prefer the `buildkite-logs` MCP server if available** — it fetches and
distills logs in one call (strips timestamps, UUIDs, progress bars):

```
# Fetch + distill a job log
download_and_distill_buildkite_log(job_id="{uuid}", org="{org}", pipeline="{pipeline}")

# Distill raw log text you already have
distill_buildkite_log_text(text="{raw_log}")
```

Fall back to direct API calls if the MCP server is unavailable.

## Auth (fallback)

Load tokens from `~/.env` (source it, don't print it):
- `CHEF_TOKEN` → `chef` org (internal)
- `CHEF_OSS_TOKEN` → `chef-oss` org (public)

Add tokens as needed for other orgs. Always `source ~/.env` before API calls.

## API Endpoints (fallback)

```bash
# Build overview — job list, states, job IDs
GET https://api.buildkite.com/v2/organizations/{org}/pipelines/{pipeline}/builds/{build}

# Raw log for a specific job (plain text, pipe to grep/tail directly)
GET https://api.buildkite.com/v2/organizations/{org}/pipelines/{pipeline}/builds/{build}/jobs/{job_id}/log.txt
```

Parse the pipeline and org from the buildkite.com URL:
`https://buildkite.com/{org}/{pipeline}/builds/{build}#{job_id_anchor}`

## Triage Workflow

### 1. Get failed jobs
```bash
source ~/.env
curl -s "https://api.buildkite.com/v2/organizations/{org}/pipelines/{pipeline}/builds/{build}" \
  -H "Authorization: ******" | python3 -c "
import json, sys
b = json.load(sys.stdin)
print('State:', b.get('state'))
print('Branch:', b.get('branch'))
print('Created:', b.get('created_at'))
for job in b.get('jobs', []):
    if job.get('state') in ('failed', 'broken'):
        print('---')
        print('Name:', job.get('name'))
        print('Exit:', job.get('exit_status'))
        print('ID:', job.get('id'))
"
```

### 2. Fetch and triage the log

**With MCP server:** call `download_and_distill_buildkite_log` with the job ID — the distilled output is already grep-ready.

**Fallback (curl):**
```bash
# Tail for immediate error
curl -s "{log_url}" -H "Authorization: ******" | tail -60

# Find specific signals
curl -s "{log_url}" -H "Authorization: ******" | grep -E "(ERROR|WARN|failed|exception)" | head -20

# For Habitat dep conflicts — find the problematic entries
curl -s "{log_url}" -H "Authorization: ******" | grep "WARN.*\*" | head -30

# Find all installed packages
curl -s "{log_url}" -H "Authorization: ******" | grep "Installed.*core/" | sort -u
```

### 3. Compare with a passing build
Fetch the same job's log from a known-good build and diff the installed
package versions to identify what changed between them.

```bash
# Key packages to compare for Habitat builds (fallback)
curl -s "{log_url}" -H "Authorization: ******" | \
  grep -E "→ Using|Installed" | grep -E "ruby|openssl|glibc|libarchive|coreutils" | sort -u
```

## Common Failure Patterns

### Habitat: "Computed runtime dependency check failed" (exit 31)
- Two versions of the same package in the dep graph
- Caused by one dep being built against an older toolchain than the others
- Look for `WARN: * core/<pkg> ( version_a  version_b )` lines in the log
- Root cause: usually a foundational package (e.g. `core/ruby31`) needs a
  rebuild against the new toolchain
- Compare with passing build to see which packages changed versions

### Habitat: "An error occured in the build!" (exit 1, Windows)
- PowerShell errors go to stderr; the log only shows the exit
- Check around `Invoke-After`, `Invoke-Install`, `Invoke-Build` markers
- Common: `Remove-Item` on a non-existent path (add `-ErrorAction SilentlyContinue`)

### Dep graph split across toolchains
- Old side: all packages share a `20240105` (Jan 2024) timestamp
- New side: packages share a `20250627` (Jun 2025) or later timestamp
- If `stable` channel on internal Bldr has new-toolchain packages but the
  foundational dep (e.g. ruby) hasn't been promoted yet → split graph

## Comparing Two Pipelines / Orgs

When the same code passes in one pipeline but fails in another, check:
1. `HAB_BLDR_CHANNEL` — internal builds often set a custom channel
2. `HAB_REFRESH_CHANNEL` — fallback channel
3. Which Bldr instance is being used (public vs internal)

```bash
# Find channel config in log
curl -s "{log_url}" -H "Authorization: Bearer $TOKEN" | \
  grep -i "HAB_BLDR_CHANNEL\|HAB_REFRESH_CHANNEL\|channel"
```

## Output Format

Report findings as:
1. **Build metadata** — org, pipeline, build#, date, branch, commit, result
2. **Failed jobs** — name, exit code
3. **Root cause** — one clear sentence
4. **Evidence** — specific package versions or error lines from the log
5. **Fix** — concrete action (promote package, add nil guard, pin version, etc.)

For dep conflicts, produce a table: package | old version | new version.
