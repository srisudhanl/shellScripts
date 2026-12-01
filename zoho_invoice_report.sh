#!/usr/bin/env bash
set -euo pipefail

# Project dir must have tsconfig.json with @ylt-gpstrack-mongo path alias
PROJECT_DIR="/Users/srisudhan/workspace/claude/replit"
DATE_DIR=$(date +%Y%m%d)
OUT_DIR="$PROJECT_DIR/scratchpad/$DATE_DIR"
mkdir -p "$OUT_DIR"
CSV_PATH="$OUT_DIR/zoho_invoice_report_${DATE_DIR}.csv"

# ── 1. Fetch from MongoDB and emit CSV to stdout ──────────────────────────────
TMPFILE="$PROJECT_DIR/.zoho_invoice_tmp.ts"
trap 'rm -f "$TMPFILE"' EXIT

cat > "$TMPFILE" <<'TSEOF'
import { withDb } from "@ylt-gpstrack-mongo/db_util.ts";

await withDb(async (ops) => {
  const rows: string[][] = [];
  let sno = 1;

  // ── Primary: vehicle_audit_log ─────────────────────────────────────────────
  const auditEmails = new Set<string>();

  await ops.findPaged(
    "vehicle_audit_log",
    { actionType: "zohoInvoiceCreated" },
    async (page: any[]) => {
      for (const doc of page) {
        const v = doc.newValue ?? {};
        const email = v.email ?? "";
        auditEmails.add(email);
        const sent = v.emailStatus === "sent";
        const reason = v.emailStatus?.startsWith("skipped:")
          ? v.emailStatus.slice("skipped:".length)
          : sent ? "" : "Timeout - no outcome logged";
        rows.push([
          String(sno++),
          v.userName ?? "",
          email,
          v.vehicleNumber ?? "",
          v.planName ?? "",
          String(v.amount ?? ""),
          v.gst?.gst_no ?? "",
          sent ? "Yes" : "No",
          reason,
        ]);
      }
    },
    { createdAt: 1 },
  );

  // ── Cross-verify: log last 7 days for silent timeouts ─────────────────────
  const sevenDaysAgo = new Date(Date.now() - 7 * 24 * 60 * 60 * 1000);
  const starts = new Map<string, any>();
  const outcomes = new Set<string>();

  await ops.findPaged(
    "log",
    { tag: "zoho_books_high_level", createdDate: { $gte: sevenDaysAgo } },
    async (page: any[]) => {
      for (const doc of page) {
        try {
          const raw: string = doc.data;
          const entry = JSON.parse(raw.slice(raw.indexOf("{")));
          if (entry.event === "createAndSendInvoice_start") {
            starts.set(entry.input?.email, entry);
          } else {
            outcomes.add(entry.toEmail);
          }
        } catch { /* skip */ }
      }
    },
    { createdDate: 1 },
  );

  for (const [email, entry] of starts) {
    // skip if already covered by vehicle_audit_log
    if (outcomes.has(email) || auditEmails.has(email)) continue;
    const inp = entry.input ?? {};
    const lineItem = inp.lineItems?.[0] ?? {};
    rows.push([
      String(sno++),
      inp.name ?? "",
      email,
      lineItem.description ?? "",
      lineItem.name ?? "",
      String(inp.amount ?? ""),
      inp.gst?.gst_no ?? "",
      "No",
      "Timeout - no outcome logged",
    ]);
  }

  const header = ["S.No","User Name","User Email","Vehicle Number","Plan Name","Amount","GST Number","Email Sent","Reason (if not sent)"];
  const escape = (v: string) => `"${v.replace(/"/g, '""')}"`;
  process.stdout.write([header, ...rows].map(r => r.map(escape).join(",")).join("\n") + "\n");
});
TSEOF

CSV_CONTENT=$(cd "$PROJECT_DIR" && bun run "$TMPFILE" 2>&1)

if [[ -z "$CSV_CONTENT" ]]; then
  echo "Error: no data returned from MongoDB."
  exit 1
fi

echo "$CSV_CONTENT" > "$CSV_PATH"

# ── 2. Render both tables ─────────────────────────────────────────────────────
python3 - "$CSV_PATH" <<'EOF'
import csv, sys
from collections import defaultdict

HEADER = "\033[1;36m"
BOLD   = "\033[1m"
YES    = "\033[1;32m"
NO     = "\033[1;31m"
RESET  = "\033[0m"

path = sys.argv[1]
with open(path, newline="", encoding="utf-8") as f:
    rows = list(csv.reader(f))

data_rows = rows[1:]

# ── summary stats ──
total   = len(data_rows)
sent    = sum(1 for r in data_rows if r[7] == "Yes")
skipped = sum(1 for r in data_rows if r[7] == "No" and r[8] != "Timeout - no outcome logged")
timeout = sum(1 for r in data_rows if r[8] == "Timeout - no outcome logged")

print(f"\nZoho Invoice Report")
print(f"───────────────────")
print(f"Total transactions    : {total}")
print(f"Email sent            : {sent}")
print(f"Email skipped/missing : {skipped}")
print(f"Timeout / failed      : {timeout}")
print(f"\nSaved to: {path}\n")

# ── invoice table ──
print("━" * 100)
print(" Invoice Table")
print("━" * 100)
print()

# Max display width per column (0-indexed); content is truncated with "..." if longer
COL_MAX = [4, 20, 28, 20, 30, 6, 15, 10, 35]

def trunc(val, col):
    m = COL_MAX[col] if col < len(COL_MAX) else 999
    return val[:m - 3] + "..." if len(val) > m else val

# Column widths = min(actual max content width, COL_MAX)
widths = [
    max(len(trunc(rows[r][c], c)) for r in range(len(rows)))
    for c in range(len(rows[0]))
]

def fmt(val, w, col, is_hdr):
    v   = trunc(val, col)
    pad = v.ljust(w)
    if is_hdr:           return f"{HEADER}{pad}{RESET}"
    if col == 7:         return f"{(YES if val=='Yes' else NO)}{pad}{RESET}"
    if col == 8 and val: return f"{NO}{pad}{RESET}"
    return pad

sep = "  " + "  ".join("─" * w for w in widths)

for i, row in enumerate(rows):
    cells = [fmt(row[c], widths[c], c, i == 0) for c in range(len(row))]
    print("  " + "  ".join(cells))
    if i == 0:
        print(sep)

# ── plan summary table ──
plan_count  = defaultdict(int)
plan_amount = defaultdict(int)
for r in data_rows:
    plan = r[4]
    plan_count[plan]  += 1
    plan_amount[plan] += int(r[5]) if r[5].isdigit() else 0

summary = sorted(plan_count.items(), key=lambda x: x[1], reverse=True)

s_hdr  = ["Plan Name", "Transactions", "Total Amount (₹)"]
s_rows = [[p, str(plan_count[p]), f"{plan_amount[p]:,}"] for p, _ in summary]
s_rows.append(["TOTAL", str(sum(plan_count.values())), f"{sum(plan_amount.values()):,}"])

all_s    = [s_hdr] + s_rows
s_widths = [max(len(all_s[r][c]) for r in range(len(all_s))) for c in range(3)]
s_sep    = "  " + "  ".join("─" * w for w in s_widths)

print(f"\n\n  {BOLD}Plan Summary{RESET}")
print(f"  {'─' * (sum(s_widths) + 4)}")

for i, row in enumerate(all_s):
    is_hdr   = i == 0
    is_total = i == len(all_s) - 1
    cells = []
    for c, val in enumerate(row):
        pad = val.ljust(s_widths[c])
        if is_hdr:   cells.append(f"{HEADER}{pad}{RESET}")
        elif is_total: cells.append(f"{BOLD}{pad}{RESET}")
        else:          cells.append(pad)
    print("  " + "  ".join(cells))
    if is_hdr:
        print(s_sep)

print(s_sep)
print()
EOF
