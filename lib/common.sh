#!/bin/bash
# =====================================================================
#  lib/common.sh  -  Shared configuration and helper functions for CRTS
#  (Complaint Registration and Tracking System)
# =====================================================================

# ---------- Paths (relative to the project folder) -------------------
CRTS_HOME="${CRTS_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
DATA_DIR="$CRTS_HOME/data"
LOG_DIR="$CRTS_HOME/logs"
CONF_DIR="$CRTS_HOME/config"
BACKUP_DIR="$CRTS_HOME/backup"
ARCHIVE_DIR="$DATA_DIR/archive"
EXPORT_DIR="$CRTS_HOME/exports"
RUN_DIR="$CRTS_HOME/run"
BIN_DIR="$CRTS_HOME/bin"

DB_FILE="$DATA_DIR/complaints.db"        # main "database" (pipe separated)
HISTORY_FILE="$DATA_DIR/history.log"     # every status change
COUNTER_FILE="$DATA_DIR/.counter"        # last used complaint number
LOCK_FILE="$DATA_DIR/.lock"              # flock target for writes
LOG_FILE="$LOG_DIR/crts.log"             # application log
ADMIN_CONF="$CONF_DIR/admin.conf"        # admin password hash (chmod 600)
FIFO_PATH="$RUN_DIR/crts.fifo"           # named pipe for the queue server
SERVER_PID="$RUN_DIR/fifo_server.pid"
SOCK_PID="$RUN_DIR/sock_server.pid"
SHM_BIN="$BIN_DIR/shm_stats"

# Record layout (one complaint per line, '|' separated):
# 1:ID 2:DATE 3:LOGIN 4:NAME 5:CATEGORY 6:PRIORITY 7:STATUS 8:ASSIGNED 9:DESCRIPTION 10:UPDATED
CATEGORIES=("Electrical" "Plumbing" "Network" "Hostel" "Academic" "Canteen" "Transport" "Other")
PRIORITIES=("Low" "Medium" "High" "Critical")
STATUSES=("Open" "In-Progress" "Resolved" "Closed" "Rejected")

# ---------- Terminal colours (off when output is not a terminal) -----
if [ -t 1 ]; then
    RED=$'\e[31m'; GREEN=$'\e[32m'; YELLOW=$'\e[33m'; BLUE=$'\e[34m'
    CYAN=$'\e[36m'; BOLD=$'\e[1m'; RESET=$'\e[0m'
else
    RED=""; GREEN=""; YELLOW=""; BLUE=""; CYAN=""; BOLD=""; RESET=""
fi

# ---------- Debug mode (Week 10: debugging shell scripts) ------------
# Run:  CRTS_DEBUG=1 ./crts.sh   -> prints every command (set -x)
if [ "${CRTS_DEBUG:-0}" = "1" ]; then
    export PS4='+ [${BASH_SOURCE##*/}:${LINENO}] '
    set -x
fi

# ---------- Messages -------------------------------------------------
info()  { printf "%s[INFO]%s %s\n"  "$GREEN"  "$RESET" "$*"; }
warn()  { printf "%s[WARN]%s %s\n"  "$YELLOW" "$RESET" "$*"; }
error() { printf "%s[ERROR]%s %s\n" "$RED"    "$RESET" "$*" >&2; }

# log_msg LEVEL MESSAGE  -> adds a line with date and user to the log file
log_msg() {
    local level="$1"; shift
    printf "%s [%s] [%s] %s\n" "$(date '+%Y-%m-%d %H:%M:%S')" "$level" "$(whoami)" "$*" >> "$LOG_FILE"
}

# ---------- Input cleaning -------------------------------------------
# Removes the field separator '|', tabs and newlines, trims spaces.
sanitize() {
    printf "%s" "$1" | tr -d '|\r\n\t' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'
}

# ---------- Locking (Week 13: synchronization & locking) -------------
# with_lock CMD ARGS...  runs a command while holding an exclusive lock,
# so two users can never write the database at the same time.
with_lock() {
    (
        flock -x -w 10 200 || { error "Could not obtain database lock"; exit 1; }
        "$@"
    ) 200>"$LOCK_FILE"
}

# ---------- Complaint ID generation ----------------------------------
# Called while holding the lock. Produces IDs like CMP-2026-0007
next_id() {
    local n
    n=$(cat "$COUNTER_FILE" 2>/dev/null || echo 0)
    n=$(( n + 1 ))
    echo "$n" > "$COUNTER_FILE"
    printf "CMP-%s-%04d" "$(date +%Y)" "$n"
}

# ---------- Validation helpers ---------------------------------------
in_list() {            # in_list VALUE ITEM1 ITEM2 ... (ignores case)
    local v="${1,,}"; shift
    local item
    for item in "$@"; do
        [ "${item,,}" = "$v" ] && { echo "$item"; return 0; }
    done
    return 1
}

valid_id() { [[ "$1" =~ ^CMP-[0-9]{4}-[0-9]{4,}$ ]]; }

# ---------- Shared-memory statistics (Week 14) -----------------------
# Counts complaints with awk and stores them in shared memory
# through the C program bin/shm_stats (if it has been compiled).
refresh_shm() {
    [ -x "$SHM_BIN" ] || return 0
    local counts
    counts=$(awk -F'|' '
        { total++; s[$7]++ }
        END { printf "%d %d %d %d %d %d", total, s["Open"], s["In-Progress"], s["Resolved"], s["Closed"], s["Rejected"] }
    ' "$DB_FILE")
    # shellcheck disable=SC2086
    "$SHM_BIN" update $counts >/dev/null 2>&1
}

# ---------- Sanity check ---------------------------------------------
require_setup() {
    if [ ! -f "$DB_FILE" ] || [ ! -f "$ADMIN_CONF" ]; then
        error "CRTS is not initialised. Run ./setup.sh first."
        exit 1
    fi
}
