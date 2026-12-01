# Shell Script Explanation — check_crashed_pods.sh

This document explains every line of the script in plain language for someone new to shell scripting.

---

## What does this script do overall?

It is an automated tool that:
1. Connects to your staging server over SSH
2. Asks Kubernetes "which pods have crashed?"
3. Downloads the logs from each crashed pod
4. Sends those logs to Claude AI for analysis
5. Writes a detailed crash report (one file per crashed pod) in the `crash_reports/` folder
6. Logs every step it takes with timestamps in `pod_check.log`

If no pods have crashed, it does nothing except write a log entry.

---

## What is a shell script?

A shell script is a plain text file full of commands — the same commands you would type in your terminal one by one. By putting them in a file, you can run them all at once, automatically, on a schedule (cron). The shell (bash) reads the file top to bottom and executes each line.

---

## Line by Line Explanation

---

### Line 1 — The Shebang

```bash
#!/usr/bin/env bash
```

**What it means:**
This is called the "shebang" line. It must always be the very first line of any shell script.

It tells the operating system: "when you run this file, use the program called `bash` to execute it."

- `#!` — this special combination of characters signals to the OS that what follows is the path to the interpreter
- `/usr/bin/env` — a helper program that searches your system's PATH to find the program you name
- `bash` — the shell language we are using

**Why use `/usr/bin/env bash` instead of just `/bin/bash`?**

On some Linux machines bash is at `/bin/bash`. On others (like macOS) it may be at `/usr/local/bin/bash`. Using `/usr/bin/env bash` works on all of them because `env` finds whichever bash is installed.

**Proof — try this in your terminal:**
```bash
which bash
# Output: /bin/bash  (on Linux) or /usr/local/bin/bash  (on macOS)
/usr/bin/env bash --version
# Output: GNU bash, version 5.x.x
```

---

### Lines 2–4 — Comments

```bash
# Checks Kubernetes pods on staging, pulls logs from crashed pods,
# analyzes the root cause using Claude, and writes a separate report
# per crashed pod inside crash_reports/.
```

**What it means:**
Any line starting with `#` is a comment. Bash completely ignores it — it is only there for humans to read. Comments explain what the code does and why.

---

### Line 6 — Safety Flags

```bash
set -euo pipefail
```

**What it means:**
`set` changes how bash behaves. This one line sets three safety rules at once.

**`-e` (exit on error)**
Normally bash runs every line even if the previous one failed. With `-e`, if any command fails, the script stops immediately.

```bash
# Without -e:
rm /file/that/doesnt/exist   # fails silently
echo "still running"          # this runs anyway — dangerous!

# With -e:
rm /file/that/doesnt/exist   # fails → script stops here
echo "still running"          # this never runs
```

**`-u` (error on undefined variable)**
Without this, if you make a typo in a variable name, bash silently uses an empty string. With `-u`, it stops and tells you.

```bash
# Without -u:
echo $STAGINGG_HOST    # typo — prints nothing, script keeps going

# With -u:
echo $STAGINGG_HOST    # error: STAGINGG_HOST: unbound variable → stops
```

**`-o pipefail` (pipe failure)**
A "pipe" connects two commands: `command1 | command2`. Without this flag, if `command1` fails but `command2` succeeds, bash considers the whole pipe successful. With `pipefail`, if any part of the pipe fails, the whole thing is treated as failed.

```bash
# Without pipefail:
cat missing_file.txt | grep "something"   # cat fails, grep succeeds → exits 0 (ok!)

# With pipefail:
cat missing_file.txt | grep "something"   # cat fails → exits non-zero (error!)
```

---

### Line 8 — Script Directory

```bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
```

**What it means:**
This finds the absolute path of the folder where the script file itself lives, no matter where you call it from.

Breaking it apart step by step:

| Part | Meaning |
|------|---------|
| `${BASH_SOURCE[0]}` | The path of this script file itself (e.g. `/home/user/crashed_pod_analysis/check_crashed_pods.sh`) |
| `dirname "..."` | Strips the filename, leaving just the folder (e.g. `/home/user/crashed_pod_analysis`) |
| `cd "..."` | Changes into that folder |
| `pwd` | Prints the current directory as an absolute path |
| `$(...)` | Runs a command and captures its output as a value |
| `"$(...)"` | The outer `$(...)` captures the result of the whole `cd && pwd` |

**Why not just use `pwd` directly?**
If you call the script from a different folder like this:
```bash
/home/user/crashed_pod_analysis/check_crashed_pods.sh
```
Then `pwd` would give your current directory, not the script's directory. `${BASH_SOURCE[0]}` always gives the script's own location.

**Proof:**
```bash
dirname "/home/user/crashed_pod_analysis/check_crashed_pods.sh"
# Output: /home/user/crashed_pod_analysis

cd "/home/user/crashed_pod_analysis" && pwd
# Output: /home/user/crashed_pod_analysis
```

---

### Lines 10–16 — Load the .env File

```bash
if [ -f "$SCRIPT_DIR/.env" ]; then
    set -a
    source "$SCRIPT_DIR/.env"
    set +a
fi
```

**What it means:**

`if [ -f "$SCRIPT_DIR/.env" ]` — checks if a file named `.env` exists in the script's directory. `-f` means "is this a regular file?" If it does not exist, the whole `if` block is skipped.

`set -a` — tells bash: "from now on, automatically export every variable you assign." This means any variable defined in `.env` automatically becomes available to child processes (like SSH and kubectl).

`source "$SCRIPT_DIR/.env"` — reads the `.env` file and runs it in the current shell. It is like copy-pasting the contents of `.env` directly into the script at this point. So if `.env` contains `STAGING_HOST="user@server.com"`, after `source` the variable `STAGING_HOST` is available.

`set +a` — turns off the auto-export. The `+` means "turn off" (opposite of `-` which means "turn on").

**`fi`** — ends the `if` block. In bash, `if` always closes with `fi` (if backwards).

**Proof — what .env looks like:**
```bash
STAGING_HOST="user@staging.gpstrack.in"
STAGING_SSH_KEY="/home/user/.ssh/staging_key"
```
After `source .env`, these variables are available in the script just as if you had typed them directly.

---

### Lines 18–19 — Timestamp and Today's Date

```bash
TIMESTAMP="$(date '+%Y-%m-%d_%H-%M-%S')"
TODAY="$(date '+%Y-%m-%d')"
```

**What it means:**
Both run the `date` command and capture its output.

`TIMESTAMP` includes hours, minutes, seconds — used in report filenames so each run creates a unique file.

`TODAY` captures only the date (no time) — used as part of the crash tracking key explained later. The reason we need a separate date-only variable is so that on a new day, the same pod crash is treated as a new event even if the restart count is the same number.

**Proof:**
```bash
date '+%Y-%m-%d_%H-%M-%S'
# Output: 2026-08-12_14-30-00   (used in filename)

date '+%Y-%m-%d'
# Output: 2026-08-12             (used in tracking key)
```

---

### Lines 20–23 — Path Variables

```bash
REPORTS_DIR="$SCRIPT_DIR/crash_reports"
TMP_DIR="$SCRIPT_DIR/tmp_logs"
LOG_FILE="$SCRIPT_DIR/pod_check.log"
ANALYSED_FILE="$SCRIPT_DIR/.analysed_pods"
```

**What it means:**
Defines where everything is stored. All paths are relative to `$SCRIPT_DIR` so they follow the script wherever it is moved.

- `REPORTS_DIR` — the folder where Claude writes the finished crash report MD files
- `TMP_DIR` — a temporary folder where pod logs are saved as plain `.log` files before being passed to Claude. Each file is deleted after Claude finishes reading it.
- `LOG_FILE` — the running log file appended on every cron run
- `ANALYSED_FILE` — a hidden file (starts with `.`) that remembers which pod crashes have already been analysed. Prevents duplicate reports for the same crash.

**Why save logs to a temp file instead of passing them in the prompt?**
Pod logs can be extremely large — tens of thousands of lines. Embedding them directly inside a shell variable and then inside a prompt string is unreliable for very large logs. Writing to a file first and telling Claude the file path is cleaner — Claude reads the file directly using its file reading tool, which handles any size.

If the script is at `/servers/monitoring/check_crashed_pods.sh`, then:
- `REPORTS_DIR`   = `/servers/monitoring/crash_reports`
- `TMP_DIR`       = `/servers/monitoring/tmp_logs`
- `LOG_FILE`      = `/servers/monitoring/pod_check.log`
- `ANALYSED_FILE` = `/servers/monitoring/.analysed_pods`

---

### Lines 24–37 — Create Directory, Touch Files, Clean Old Entries

```bash
mkdir -p "$REPORTS_DIR"
touch "$ANALYSED_FILE"

if [ -s "$ANALYSED_FILE" ]; then
    CUTOFF="$(date -d '7 days ago' '+%Y-%m-%d' 2>/dev/null || date -v-7d '+%Y-%m-%d')"
    grep -v "" "$ANALYSED_FILE" | while IFS= read -r entry; do
        entry_date="${entry##*:}"
        if [[ "$entry_date" < "$CUTOFF" ]]; then
            :
        else
            echo "$entry"
        fi
    done > "${ANALYSED_FILE}.tmp" && mv "${ANALYSED_FILE}.tmp" "$ANALYSED_FILE" || true
fi
```

**`mkdir -p "$REPORTS_DIR"`**
Creates the `crash_reports/` folder if it does not already exist. `-p` means no error if the folder is already there.

**`touch "$ANALYSED_FILE"`**
`touch` creates a file if it does not exist. If it already exists, it does nothing. This ensures `.analysed_pods` is always present before we try to read or write it.

**The cleanup block — why it exists:**
The `.analysed_pods` file grows over time as more crashes are recorded. Entries from months ago are useless. This block removes entries older than 7 days so the file stays small and clean.

**How the cleanup works step by step:**

`[ -s "$ANALYSED_FILE" ]` — `-s` means "file exists AND has content". If the file is empty, skip the cleanup (nothing to clean).

`CUTOFF="$(date -d '7 days ago' ...)"` — calculates the date 7 days ago. The `2>/dev/null || date -v-7d` part handles the difference between Linux (`-d '7 days ago'`) and macOS (`-v-7d`) since these two systems use different date command options.

`entry_date="${entry##*:}"` — extracts the date from the end of each entry. `##*:` strips everything up to and including the last `:` character, leaving only the date. For example:
```
entry = "fcp-deploy-5d7b56db5c-nsvch:1:2026-08-05"
entry_date = "2026-08-05"
```

`if [[ "$entry_date" < "$CUTOFF" ]]` — compares dates as strings. Since dates are in `YYYY-MM-DD` format, alphabetical order equals chronological order. If the entry's date is before the cutoff, it is old — the `:` (no-op command) does nothing, effectively dropping it. Otherwise `echo "$entry"` keeps it.

`> "${ANALYSED_FILE}.tmp" && mv ... "$ANALYSED_FILE"` — writes filtered results to a temporary file first, then renames it over the original. This is the safe way to rewrite a file — if something goes wrong mid-write, the original is not corrupted.

`|| true` — if anything in the cleanup fails, continue anyway. Cleanup failure should never stop the main job.

---

### Lines 25–29 — The log() Function

```bash
log() {
    local msg="[$(date '+%Y-%m-%d %H:%M:%S')] $*"
    echo "$msg"
    echo "$msg" >> "$LOG_FILE"
}
```

**What it means:**
This defines a reusable function called `log`. A function is a named block of commands you can call multiple times.

`log()` — declares a function named `log`. The `()` means it takes no named parameters (arguments are accessed via `$*`).

`local msg=...` — creates a variable `msg` that only exists inside this function (`local` means it disappears when the function ends). It builds a string with:
- `[$(date '+%Y-%m-%d %H:%M:%S')]` — current timestamp in square brackets
- `$*` — everything passed to the function when called (all arguments joined together)

`echo "$msg"` — prints the message to the terminal (stdout)

`echo "$msg" >> "$LOG_FILE"` — appends the same message to the log file. `>>` means append (add to end). A single `>` would overwrite the file — `>>` keeps existing content.

**How to call it:**
```bash
log "Hello world"
# Prints to terminal:  [2026-08-12 14:30:00] Hello world
# Appends to log file: [2026-08-12 14:30:00] Hello world
```

---

### Lines 35–36 — Required Variable Validation

```bash
SSH_HOST="${STAGING_HOST:?STAGING_HOST env var is not set}"
SSH_KEY="${STAGING_SSH_KEY:?STAGING_SSH_KEY env var is not set}"
```

**What it means:**
The `:?` is a special bash operator meaning: "use this variable's value, but if it is empty or not set, print the message after `?` and exit immediately."

So `${STAGING_HOST:?STAGING_HOST env var is not set}` means:
- If `STAGING_HOST` has a value → use it, assign to `SSH_HOST`
- If `STAGING_HOST` is empty or missing → print `STAGING_HOST env var is not set` and stop the script

**Proof:**
```bash
# If .env is missing STAGING_HOST:
./check_crashed_pods.sh
# Output: check_crashed_pods.sh: line 35: STAGING_HOST: STAGING_HOST env var is not set
# Script stops here — does not continue
```

This is much better than the script silently proceeding with an empty variable and failing confusingly later.

---

### Lines 37–38 — Static Configuration

```bash
NAMESPACE="default"
MAX_PODS=2
```

Simple variable assignments:
- `NAMESPACE` — which Kubernetes namespace to check (groups of pods on a cluster)
- `MAX_PODS` — never process more than 2 crashed pods per run. Kept low because full logs (no line limit) can be very large — processing too many at once would make the script slow and send too much data to Claude

---

### Line 41 — Build the SSH Command

```bash
SSH_CMD="ssh -i $SSH_KEY -o StrictHostKeyChecking=no -o ConnectTimeout=15 $SSH_HOST"
```

**What it means:**
Stores the full SSH command in a variable so it can be reused throughout the script without typing it every time.

| Part | Meaning |
|------|---------|
| `ssh` | The SSH program that connects to remote servers |
| `-i $SSH_KEY` | Use this private key file for authentication (instead of a password) |
| `-o StrictHostKeyChecking=no` | Skip the "do you trust this host?" interactive prompt — required for cron since there is no user to click yes |
| `-o ConnectTimeout=15` | Give up after 15 seconds if the server does not respond |
| `$SSH_HOST` | The server address (e.g. `user@staging.gpstrack.in`) |

**How it is used later:**
```bash
$SSH_CMD kubectl get pods
# Expands to:
ssh -i /home/user/.ssh/key -o StrictHostKeyChecking=no -o ConnectTimeout=15 user@staging.gpstrack.in kubectl get pods
```

---

### Lines 46–49 — Get the Pod List

```bash
RAW_PODS=$($SSH_CMD kubectl get pods -n "$NAMESPACE" --no-headers 2>/dev/null) || {
    log "ERROR: Could not reach $SSH_HOST or kubectl failed"
    exit 1
}
```

**What it means:**

`$SSH_CMD kubectl get pods` — connects to the staging server and runs `kubectl get pods` there. `kubectl` is the Kubernetes command-line tool. `get pods` lists all pods and their status.

`-n "$NAMESPACE"` — only show pods in the `default` namespace.

`--no-headers` — removes the column header row from the output so we get pure data like:
```
app-server-xyz   Running   0    2d
gps-server-abc   CrashLoopBackOff   12   5m
```

`2>/dev/null` — redirects error messages (stderr, file descriptor 2) to `/dev/null` (a black hole that discards everything). This prevents SSH warnings from appearing in the output or log.

`|| { ... }` — the `||` means "OR". If the command on the left fails, run the block on the right. So if SSH or kubectl fails, log an error and `exit 1` (exit with error code 1, meaning failure).

**Proof — what `kubectl get pods` output looks like:**
```
NAME                    READY   STATUS             RESTARTS   AGE
app-server-6f9d-xyz     1/1     Running            0          2d
gps-server-abc-7c2k     0/1     CrashLoopBackOff   14         5m
socket-server-xyz       1/1     Running            2          1d
```

---

### Lines 53–57 — Filter Crashed Pods

```bash
CRASHED_PODS=$(echo "$RAW_PODS" | awk '
    $1 ~ /^kwatch/ { next }
    $3 ~ /CrashLoopBackOff|OOMKilled|Error/ { print $1, $3, $4; next }
    $4+0 > 0 { print $1, $3, $4 }
' | head -n "$MAX_PODS")
```

**What it means:**

`echo "$RAW_PODS"` — prints the raw pod list.

`|` — the pipe character. Takes the output of the left command and feeds it as input to the right command.

`awk '...'` — `awk` is a text processing tool. It reads input line by line and applies rules. Each line from `kubectl get pods` is one row.

In `awk`, fields (columns) are referenced as `$1`, `$2`, `$3`, `$4`:
- `$1` = pod name
- `$2` = READY
- `$3` = STATUS
- `$4` = RESTARTS

**Rule 0 — Exclusion:**
```awk
$1 ~ /^kwatch/ { next }
```
This runs **before** every other rule. `$1 ~ /^kwatch/` means "if the pod name starts with `kwatch`". The `^` means "starts with". If it matches, `next` immediately skips to the next line — the pod is completely ignored, no other rules are checked for it.

Why exclude `kwatch`? It is a Kubernetes watcher pod that had one crash 48 days ago and has been running fine since. It is not an application pod — monitoring it would generate noise without any useful signal.

**Rule 1 — Actively bad status:**
```awk
$3 ~ /CrashLoopBackOff|OOMKilled|Error/ { print $1, $3, $4; next }
```
`$3 ~ /pattern/` means "if the STATUS column matches this pattern". The `~` is the match operator. `|` inside the pattern means OR. If the pod is in `CrashLoopBackOff`, `OOMKilled`, or `Error` state, print its name, status, and restart count. Then `next` skips to the next line so Rule 2 is not also checked for this pod.

**Rule 2 — Recovered but has crash history:**
```awk
$4+0 > 0 { print $1, $3, $4 }
```
`$4+0` converts the RESTARTS column to a number. The `+0` forces numeric comparison — without it, `awk` might treat the value as text. If a pod has restarted at least once (even if it is currently Running), it crashed at some point and should be analysed.

Note: when kubectl shows `1 (144m ago)`, awk reads `$4` as just `1` — it stops at the space. So the `(144m ago)` part does not interfere.

`head -n "$MAX_PODS"` — takes only the first 2 results (MAX_PODS=2).

**Proof using your actual staging server output:**
```
fap-deploy-f5984c8c4-cwm7x    1/1  Running  0              6h49m
fcp-deploy-5d7b56db5c-nsvch   1/1  Running  1 (144m ago)   4h27m
kwatch-7484b8fd57-n6gln       1/1  Running  1 (48d ago)    79d
rabbitmq-0                    1/1  Running  0              6h49m
```
**Output after awk:**
```
fcp-deploy-5d7b56db5c-nsvch Running 1
```
- `fap-deploy` and `rabbitmq-0` → RESTARTS=0 → ignored ✓
- `kwatch` → excluded by Rule 0 → ignored ✓
- `fcp-deploy-5d7b56db5c-nsvch` → RESTARTS=1 → picked up ✓

---

### Lines 58–63 — Exit Early If No Crashes

```bash
if [ -z "$CRASHED_PODS" ]; then
    log "All pods healthy — no reports written"
    log "Run finished"
    log "========================================================"
    exit 0
fi
```

**What it means:**

`[ -z "$CRASHED_PODS" ]` — checks if the variable is empty. `-z` stands for "zero length". If `awk` found no crashed pods, `CRASHED_PODS` will be an empty string.

`exit 0` — exits the script with code 0, which means success. In Unix, exit code 0 = all good, any other number = some kind of error.

So if all pods are healthy, we log "all good" and quit. No report files are written — that is intentional. Reports only exist when something is wrong.

---

### Lines 65–68 — Log Which Pods Are Crashed

```bash
log "Crashed/restarting pods found:"
while IFS= read -r line; do
    log "  → $line"
done <<< "$CRASHED_PODS"
```

**What it means:**

`while ... do ... done` — a loop. Keeps running as long as the condition is true.

`IFS= read -r line` — reads one line at a time from the input.
- `IFS=` — sets the Internal Field Separator to empty, which prevents bash from splitting the line on spaces. Without this, a pod name like `app-server-6f9d xyz` would be split into two pieces.
- `-r` — prevents backslash characters from being treated as escape sequences.
- `line` — the variable that receives each line.

`<<< "$CRASHED_PODS"` — the `<<<` is called a "here-string". It feeds the value of the variable as input to the `while` loop, one line at a time.

**Result in the log file:**
```
[2026-08-12 14:30:01] Crashed/restarting pods found:
[2026-08-12 14:30:01]   → gps-server-abc CrashLoopBackOff 14
[2026-08-12 14:30:01]   → socket-server OOMKilled 3
```

---

### Line 71 — Counter Variable

```bash
REPORTS_WRITTEN=0
```

A simple counter starting at zero. At the end it tells us how many reports were written. We increment it inside the loop with `$((REPORTS_WRITTEN + 1))`.

---

### Lines 73–76 — Extract Pod Details

```bash
while IFS= read -r line; do
    POD=$(echo "$line" | awk '{print $1}')
    STATUS=$(echo "$line" | awk '{print $2}')
    RESTARTS=$(echo "$line" | awk '{print $3}')
```

**What it means:**
Loops over each crashed pod line. For each line, splits it into three variables:
- `POD` — the pod name (column 1)
- `STATUS` — the status (column 2)
- `RESTARTS` — the restart count (column 3)

`echo "$line" | awk '{print $1}'` — pipes the current line into awk and prints only the first column.

**Example:**
```
line = "gps-server-abc CrashLoopBackOff 14"

POD      = "gps-server-abc"
STATUS   = "CrashLoopBackOff"
RESTARTS = "14"
```

---

### The ANALYSED_KEY — How Duplicate Prevention Works

```bash
ANALYSED_KEY="${POD}:${RESTARTS}:${TODAY}"
```

This is the most important logic in the skip system. It builds a unique string combining three pieces:

| Part | Example value | Purpose |
|------|--------------|---------|
| `$POD` | `fcp-deploy-5d7b56db5c-nsvch` | Which pod |
| `$RESTARTS` | `1` | Which crash (how many times it has restarted) |
| `$TODAY` | `2026-08-12` | Which day |

**Why all three are needed:**

**Without the date** — the key would be `pod:1`. After the daily server restart resets all counts to 0, the pod crashes again the next day and shows `RESTARTS=1` again. The key is still `pod:1` — already in the file — so the new crash gets skipped. Wrong.

**With the date** — the key is `pod:1:2026-08-12` on day 1 and `pod:1:2026-08-13` on day 2. These are different keys, so the day-2 crash is correctly analysed as a new event.

**What the `.analysed_pods` file looks like:**
```
fcp-deploy-5d7b56db5c-nsvch:1:2026-08-12
gps-server-abc:3:2026-08-11
fcp-deploy-5d7b56db5c-nsvch:1:2026-08-13
```

**The full scenario with your server:**
```
Aug 12 — pod crashes → RESTARTS=1
  key = "fcp-deploy-5d7b56db5c-nsvch:1:2026-08-12"
  → not in file → analyse → save key

Aug 12 (cron runs again) — pod still Running, RESTARTS=1
  key = "fcp-deploy-5d7b56db5c-nsvch:1:2026-08-12"
  → already in file → SKIP ✓

Aug 13 — daily restart resets counts → pod crashes → RESTARTS=1 again
  key = "fcp-deploy-5d7b56db5c-nsvch:1:2026-08-13"  ← date changed
  → NOT in file → analyse fresh ✓

Aug 13 (cron runs again) — RESTARTS still 1
  key = "fcp-deploy-5d7b56db5c-nsvch:1:2026-08-13"
  → already in file → SKIP ✓
```

---

### The Skip Check

```bash
if grep -qx "$ANALYSED_KEY" "$ANALYSED_FILE" 2>/dev/null; then
    log "Skipping $POD (restarts=$RESTARTS) — already analysed for this crash"
    continue
fi
```

`grep -qx "$ANALYSED_KEY"` — searches for an exact whole-line match (`-x`) of the key in the file. `-q` means quiet — do not print anything, just return success or failure.

`continue` — skips the rest of the current loop iteration and moves to the next pod. The pod is not analysed, no report is written.

---

### Build the Report Filename

```bash
REPORT_FILE="$REPORTS_DIR/${POD}_restarts${RESTARTS}_${TIMESTAMP}.md"
```

Creates a unique filename combining the pod name, restart count, and timestamp.

**Example result:**
```
crash_reports/fcp-deploy-5d7b56db5c-nsvch_restarts1_2026-08-12_14-30-00.md
```

The restart count is included in the filename so you can immediately tell which crash the report belongs to when browsing the folder.

---

### Lines 87–89 — Download Pod Logs

```bash
TMP_LOG_FILE="$TMP_DIR/${POD}_${TIMESTAMP}.log"

$SSH_CMD kubectl logs -n "$NAMESPACE" "$POD" --previous 2>/dev/null \
    > "$TMP_LOG_FILE" \
    || echo "[no logs available — previous container logs not retained]" > "$TMP_LOG_FILE"

LINE_COUNT=$(wc -l < "$TMP_LOG_FILE" | tr -d ' ')
log "  Got $LINE_COUNT log lines → $TMP_LOG_FILE"
```

**What it means:**

`TMP_LOG_FILE` — builds a unique filename for this pod's temporary log file using the pod name and timestamp. Example: `tmp_logs/fcp-deploy-5d7b56db5c-nsvch_2026-08-12_14-30-00.log`

`kubectl logs --previous > "$TMP_LOG_FILE"` — downloads the **complete** logs from the crashed (previous) container and writes them directly into the temp file using `>`. This avoids storing a potentially huge log in a shell variable.

`|| echo "..." > "$TMP_LOG_FILE"` — if `--previous` fails (Kubernetes only retains previous container logs for a limited time), writes a clear message into the temp file instead. The file always exists after this line so Claude always has something to read.

**Why a temp file instead of a variable?**
Previously the logs were stored in a `$LOGS` shell variable and pasted directly into the prompt string. For very large logs this is unreliable — shell variables and prompt strings have practical size limits. Writing to a file first and telling Claude the file path is the correct approach — Claude reads the file directly using its file-reading capability, which handles any size.

`wc -l < "$TMP_LOG_FILE"` — counts the lines in the file. The `<` feeds the file as input to `wc` (instead of `cat file | wc -l` which is equivalent but less efficient).

---

### Line 91 — Count Log Lines

```bash
LINE_COUNT=$(echo "$LOGS" | wc -l | tr -d ' ')
```

`wc -l` — counts the number of lines. `wc` stands for "word count", `-l` means "count lines".

`tr -d ' '` — `tr` is translate/delete. `-d ' '` deletes all space characters. This is needed because `wc -l` outputs something like `  500` with leading spaces — `tr` strips them so we get just `500`.

**Proof:**
```bash
echo -e "line1\nline2\nline3" | wc -l
# Output:       3   (with spaces)

echo -e "line1\nline2\nline3" | wc -l | tr -d ' '
# Output: 3   (clean)
```

---

### Lines 97–124 — Build the Claude Prompt

```bash
PROMPT="You are analyzing Kubernetes pod crash logs...
$LOGS
--- LOGS END ---"
```

**What it means:**
Builds a multiline string in a variable. The string contains:
1. Instructions telling Claude what role to play and what to look for
2. The pod's name, status, restart count
3. Exact sections to write in the report (Summary, Root Cause, etc.)
4. The actual log text embedded between `--- LOGS START ---` and `--- LOGS END ---` markers

Variables like `$POD`, `$STATUS`, `$LOGS` are expanded (replaced with their actual values) inside double-quoted strings.

---

### Send to Claude — Read File, Analyze, Write Report

```bash
echo "$PROMPT" | claude -p 2>/dev/null && {
    log "  Claude analysis and report complete"
} || {
    cat > "$REPORT_FILE" <<EOF
...minimal fallback report...
EOF
    log "  WARNING: Claude failed — minimal report written"
}
```

**What it means:**

`echo "$PROMPT" | claude -p` — pipes the prompt into Claude. The prompt tells Claude:
1. The path to the temp log file (`$TMP_LOG_FILE`) — Claude reads this file directly
2. The path to write the finished report (`$REPORT_FILE`) — Claude writes the MD file directly
3. The exact markdown structure and sections to include

This is different from the old approach where the script captured Claude's output (`ANALYSIS=$(...)`) and then wrote the file itself. Now Claude is responsible for both reading the log file and writing the report file — the script just tells it where things are.

`&& { ... }` — if Claude succeeded, log that the report is done.

`|| { ... }` — if Claude fails (not logged in, network error, etc.), the script writes a minimal fallback report itself so there is always something in `crash_reports/` even if Claude is unavailable.

### Cleanup Temp Log File

```bash
rm -f "$TMP_LOG_FILE"
log "  Temp log file removed: $TMP_LOG_FILE"
```

After Claude has read the log file and written the report, the temp file is deleted. `-f` means force — no error if the file somehow does not exist. This keeps `tmp_logs/` empty between runs.

---

### Lines 134–156 — Write the Report File

```bash
{
cat <<EOF
# Crash Report — $POD
...
$ANALYSIS
...
$LOGS
EOF
} > "$REPORT_FILE"
```

**What it means:**

`{ ... }` — a group block. Everything inside is treated as one unit whose combined output can be redirected.

`cat <<EOF ... EOF` — this is called a **heredoc** (here document). It writes everything between the two `EOF` markers as text. Variables like `$POD`, `$ANALYSIS`, `$LOGS` are expanded to their actual values. The final `EOF` must be at the start of the line with no spaces before it.

`> "$REPORT_FILE"` — redirects the entire output of the group block into the report file. Single `>` creates the file (or overwrites if it exists).

**Result:** A fully formatted markdown file is created containing the pod details, Claude's analysis, and the raw logs.

---

### Save the Analysed Key

```bash
echo "$ANALYSED_KEY" >> "$ANALYSED_FILE"
```

After the report is written, appends the key (`pod:restart_count:date`) to `.analysed_pods`. On every future cron run, the skip check finds this entry and does not analyse the same crash again.

`>>` means append — adds to the end of the file without touching existing content.

---

### Increment Counter

```bash
REPORTS_WRITTEN=$((REPORTS_WRITTEN + 1))
```

`$(( ))` — double parentheses perform arithmetic in bash. This adds 1 to the counter each time a report is written.

**Proof:**
```bash
X=3
X=$((X + 1))
echo $X
# Output: 4
```

---

### Line 161 — End of Loop

```bash
done <<< "$CRASHED_PODS"
```

Closes the `while` loop. The `<<< "$CRASHED_PODS"` feeds the crashed pod list into the loop — the same here-string pattern seen earlier. Each iteration processes one pod.

---

### Lines 163–165 — Final Log

```bash
log "Done — $REPORTS_WRITTEN report(s) written to $REPORTS_DIR"
log "Run finished"
log "========================================================"
```

Writes a summary to the log file. After a full run the log looks like:

```
[2026-08-12 14:30:00] ========================================================
[2026-08-12 14:30:00] Run started
[2026-08-12 14:30:01] Connecting to user@staging.gpstrack.in — listing pods in namespace: default
[2026-08-12 14:30:03] kubectl response received — scanning for crashed pods
[2026-08-12 14:30:03] Crashed/restarting pods found:
[2026-08-12 14:30:03]   → gps-server-abc CrashLoopBackOff 14
[2026-08-12 14:30:03] --- Processing pod: gps-server-abc ---
[2026-08-12 14:30:03]   Status:   CrashLoopBackOff
[2026-08-12 14:30:03]   Restarts: 14
[2026-08-12 14:30:03]   Pulling logs...
[2026-08-12 14:30:05]   Got 487 log lines
[2026-08-12 14:30:05]   Sending to Claude for analysis...
[2026-08-12 14:30:35]   Claude analysis complete
[2026-08-12 14:30:35]   Report written: /path/to/crash_reports/gps-server-abc_2026-08-12_14-30-00.md
[2026-08-12 14:30:35] Done — 1 report(s) written to /path/to/crash_reports
[2026-08-12 14:30:35] Run finished
[2026-08-12 14:30:35] ========================================================
```

The separator lines `====` make it easy to visually find where each run starts and ends when you scroll through a long log file.

---

## Full Data Flow Summary

```
.env file
    ↓ (credentials loaded)
Cleanup .analysed_pods — remove entries older than 7 days
    ↓
SSH into staging server
    ↓
kubectl get pods
    ↓
awk filters pods (skip kwatch, catch RESTARTS > 0 or bad STATUS)
    ↓ (loop — one iteration per crashed pod, max 2)
Build key = pod:restart_count:today's_date
    ↓
Is key already in .analysed_pods?
    YES → skip (same crash, already reported)
    NO  ↓
kubectl logs --previous  →  written to tmp_logs/pod_timestamp.log
    ↓
echo prompt | claude -p
    Claude reads tmp_logs/pod_timestamp.log
    Claude analyzes the logs
    Claude writes crash_reports/pod_restarts1_timestamp.md directly
    ↓
rm tmp_logs/pod_timestamp.log  →  temp file cleaned up
    ↓
append key to .analysed_pods  →  skip on all future runs for this crash
    ↓
log() → pod_check.log
```

---

## Key Bash Concepts Used — Quick Reference

| Concept | Syntax | Meaning |
|---------|--------|---------|
| Variable assignment | `X="hello"` | Store a value |
| Use a variable | `$X` or `"$X"` | Read the value |
| Command substitution | `$(command)` | Run command, use its output as a value |
| Pipe | `cmd1 \| cmd2` | Feed output of cmd1 as input to cmd2 |
| Redirect to file | `> file` | Write output to file (overwrite) |
| Append to file | `>> file` | Add output to end of file |
| Discard output | `2>/dev/null` | Throw away error messages |
| If condition | `if [ ... ]; then ... fi` | Run block only if condition is true |
| While loop | `while ...; do ... done` | Repeat block while condition is true |
| Function | `name() { ... }` | Define reusable block of commands |
| OR operator | `cmd1 \|\| cmd2` | Run cmd2 only if cmd1 failed |
| AND operator | `cmd1 && cmd2` | Run cmd2 only if cmd1 succeeded |
| Arithmetic | `$((X + 1))` | Do math |
| Check empty string | `[ -z "$X" ]` | True if variable is empty |
| Check file exists | `[ -f "$X" ]` | True if file exists |
| Heredoc | `cat <<EOF ... EOF` | Write a multiline block of text |
