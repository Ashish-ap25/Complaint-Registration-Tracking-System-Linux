#!/bin/bash
# =====================================================================
#  crts.sh  -  Complaint Registration and Tracking System (main program)
#
#  Interactive:      ./crts.sh
#  Command line:     ./crts.sh add <login> <name> <category> <priority> <description>
#                    ./crts.sh status <COMPLAINT-ID>
#                    ./crts.sh stats
#                    ./crts.sh help
#  Debug mode:       CRTS_DEBUG=1 ./crts.sh      (or: bash -x crts.sh)
# =====================================================================

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
source "$SCRIPT_DIR/lib/common.sh"

TMP_FILE=""

# ---------- Signal handling (week 9: trap) ----------------------------
cleanup() {
    [ -n "$TMP_FILE" ] && rm -f "$TMP_FILE"
}
on_interrupt() {
    echo
    warn "Interrupted (Ctrl+C). Unsaved input discarded - returning safely."
    log_msg INFO "Session interrupted by signal"
    cleanup
    exit 130
}
trap cleanup EXIT
trap on_interrupt INT TERM
trap '' TSTP                                # ignore Ctrl+Z inside the menu

# =====================================================================
#  Database operations
# =====================================================================

# _append_record LOGIN NAME CATEGORY PRIORITY DESC  (called under lock)
_append_record() {
    local id now
    id=$(next_id)
    now=$(date '+%Y-%m-%d %H:%M')
    printf "%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n" \
        "$id" "$now" "$1" "$2" "$3" "$4" "Open" "Unassigned" "$5" "$now" >> "$DB_FILE"
    printf "%s|%s|%s|%s|%s\n" "$now" "$id" "-" "Open" "Complaint registered by $1" >> "$HISTORY_FILE"
    echo "$id"
}

# add_complaint LOGIN NAME CATEGORY PRIORITY DESC -> prints new ID
add_complaint() {
    local login name cat pri desc
    login=$(sanitize "$1"); name=$(sanitize "$2")
    desc=$(sanitize "$5")
    cat=$(in_list "$3" "${CATEGORIES[@]}") || { error "Invalid category '$3'"; return 1; }
    pri=$(in_list "$4" "${PRIORITIES[@]}") || { error "Invalid priority '$4'"; return 1; }
    if [ -z "$login" ] || [ -z "$name" ]; then error "Login and name are required"; return 1; fi
    if [ ${#desc} -lt 10 ]; then error "Description must be at least 10 characters"; return 1; fi
    if [ ${#desc} -gt 300 ]; then error "Description must be at most 300 characters"; return 1; fi

    local id
    id=$(with_lock _append_record "$login" "$name" "$cat" "$pri" "$desc") || return 1
    log_msg ADD "$id registered by $login ($cat/$pri)"
    refresh_shm
    echo "$id"
}

# get_record ID -> prints the raw line (exit 1 if not found)
get_record() {
    grep -m1 "^$1|" "$DB_FILE"
}

# _set_field ID FIELD_NO VALUE  (called under lock) - rewrites the file with awk
_set_field() {
    TMP_FILE=$(mktemp "$DATA_DIR/.tmp.XXXXXX")
    awk -F'|' -v OFS='|' -v id="$1" -v f="$2" -v val="$3" -v now="$(date '+%Y-%m-%d %H:%M')" '
        $1 == id { $f = val; $10 = now }
        { print }
    ' "$DB_FILE" > "$TMP_FILE" && cat "$TMP_FILE" > "$DB_FILE"   # cat keeps inode & perms
    rm -f "$TMP_FILE"; TMP_FILE=""
}

# update_status ID NEW_STATUS REMARK
update_status() {
    local id="$1" new remark old
    new=$(in_list "$2" "${STATUSES[@]}") || { error "Invalid status '$2'"; return 1; }
    remark=$(sanitize "$3"); [ -z "$remark" ] && remark="Status changed"
    old=$(get_record "$id" | cut -d'|' -f7)
    [ -z "$old" ] && { error "Complaint $id not found"; return 1; }
    if [ "$old" = "Closed" ]; then error "$id is already Closed and cannot be changed"; return 1; fi
    with_lock _set_field "$id" 7 "$new"
    printf "%s|%s|%s|%s|%s\n" "$(date '+%Y-%m-%d %H:%M')" "$id" "$old" "$new" "$remark" >> "$HISTORY_FILE"
    log_msg UPDATE "$id: $old -> $new ($remark)"
    refresh_shm
    info "$id: $old -> $new"
}

# assign_complaint ID STAFF
assign_complaint() {
    local id="$1" staff
    staff=$(sanitize "$2")
    get_record "$id" >/dev/null || { error "Complaint $id not found"; return 1; }
    [ -z "$staff" ] && { error "Staff name required"; return 1; }
    with_lock _set_field "$id" 8 "$staff"
    printf "%s|%s|%s|%s|%s\n" "$(date '+%Y-%m-%d %H:%M')" "$id" "-" "-" "Assigned to $staff" >> "$HISTORY_FILE"
    log_msg ASSIGN "$id assigned to $staff"
    info "$id assigned to $staff"
}

# =====================================================================
#  Display helpers
# =====================================================================

show_record() {            # pretty-print one complaint card
    local line="$1"
    IFS='|' read -r id date login name cat pri status staff desc upd <<< "$line"
    local colour="$YELLOW"
    case "$status" in
        Open)        colour="$RED" ;;
        In-Progress) colour="$YELLOW" ;;
        Resolved|Closed) colour="$GREEN" ;;
        Rejected)    colour="$BLUE" ;;
    esac
    cat <<EOF
${BOLD}----------------------------------------------------------${RESET}
 Complaint ID : ${BOLD}$id${RESET}
 Filed on     : $date   by $name ($login)
 Category     : $cat        Priority: $pri
 Status       : ${colour}${status}${RESET}
 Assigned to  : $staff
 Last update  : $upd
 Description  : $desc
${BOLD}----------------------------------------------------------${RESET}
EOF
}

print_table() {            # reads DB lines on stdin and prints a table
    awk -F'|' '
        BEGIN {
            printf "%-14s %-16s %-14s %-11s %-9s %-12s %-12s\n", "ID","DATE","NAME","CATEGORY","PRIORITY","STATUS","ASSIGNED"
            printf "%s\n", "------------------------------------------------------------------------------------------"
        }
        { printf "%-14s %-16s %-14.14s %-11s %-9s %-12s %-12.12s\n", $1,$2,$4,$5,$6,$7,$8; n++ }
        END { printf "%s\n%d record(s)\n", "------------------------------------------------------------------------------------------", n }
    '
}

show_history() {           # timeline of one complaint
    local id="$1"
    echo "${BOLD}History of $id${RESET}"
    grep "|$id|" "$HISTORY_FILE" | awk -F'|' '{ printf "  %s  %-12s -> %-12s %s\n", $1, $3, $4, $5 }'
}

# choose "Prompt" item1 item2 ... -> echoes chosen item
choose() {
    local prompt="$1"; shift
    local i=1 item opt
    for item in "$@"; do printf "  %d) %s\n" "$i" "$item" >&2; i=$((i+1)); done
    while true; do
        read -r -p "$prompt [1-$#]: " opt
        if [[ "$opt" =~ ^[0-9]+$ ]] && [ "$opt" -ge 1 ] && [ "$opt" -le $# ]; then
            echo "${!opt}"; return 0
        fi
        warn "Enter a number between 1 and $#" >&2
    done
}

pause() { read -r -p "Press Enter to continue..." _; }

# =====================================================================
#  User features
# =====================================================================

register_ui() {
    echo "${BOLD}${CYAN}== Register a New Complaint ==${RESET}"
    local name login cat pri desc id
    read -r -p "Your full name      : " name
    read -r -p "Login / Roll number : " login
    [ -z "$login" ] && login=$(whoami)
    echo "Category:";  cat=$(choose "Select category" "${CATEGORIES[@]}")
    echo "Priority:";  pri=$(choose "Select priority" "${PRIORITIES[@]}")
    read -r -p "Describe the problem (10-300 chars): " desc
    if id=$(add_complaint "$login" "$name" "$cat" "$pri" "$desc"); then
        echo "${GREEN}${BOLD}Complaint registered successfully!${RESET}"
        echo "Your complaint ID is: ${BOLD}$id${RESET}  (save it to track status)"
    fi
}

track_ui() {
    local id line
    read -r -p "Enter complaint ID (e.g. CMP-$(date +%Y)-0001): " id
    id=$(echo "$id" | tr '[:lower:]' '[:upper:]' | tr -d ' ')
    valid_id "$id" || { error "Invalid ID format"; return; }
    if line=$(get_record "$id"); then
        show_record "$line"
        show_history "$id"
    else
        error "No complaint found with ID $id"
    fi
}

my_complaints_ui() {
    local login
    read -r -p "Login / Roll number [$(whoami)]: " login
    login=${login:-$(whoami)}
    awk -F'|' -v u="$login" 'tolower($3) == tolower(u)' "$DB_FILE" | print_table
}

system_info_ui() {         # week 4-5: user & session commands
    echo "${BOLD}== System / Session Information ==${RESET}"
    printf "%-18s: %s\n" "Logged in as"   "$(whoami)"
    printf "%-18s: %s\n" "User ID"        "$(id)"
    printf "%-18s: %s\n" "Terminal (tty)" "$(tty -s && tty || echo "not a terminal")"
    printf "%-18s: %s\n" "Kernel (uname)"  "$(uname -srm)"
    printf "%-18s: %s\n" "Hostname"       "$(uname -n)"
    printf "%-18s: %s\n" "Date"           "$(date)"
    printf "%-18s: %s\n" "Uptime"         "$(uptime -p 2>/dev/null || uptime)"
    echo "Users currently logged in (who):"
    who | sed 's/^/   /' || true
    printf "%-18s: %s\n" "Database size" "$(du -h "$DB_FILE" | cut -f1) ($(wc -l < "$DB_FILE") complaints)"
}

# =====================================================================
#  Admin features
# =====================================================================

admin_login() {
    local pass hash tries=0
    while [ $tries -lt 3 ]; do
        read -r -s -p "Admin password: " pass; echo
        hash=$(printf "%s" "$pass" | sha256sum | awk '{print $1}')
        if [ "$hash" = "$(cat "$ADMIN_CONF")" ]; then
            log_msg LOGIN "Admin login successful"
            return 0
        fi
        tries=$((tries + 1))
        warn "Wrong password ($tries/3)"
    done
    log_msg SECURITY "Admin login failed 3 times"
    error "Too many failed attempts."
    return 1
}

filter_ui() {
    echo "Filter by: 1) Status  2) Category  3) Priority  4) Date (YYYY-MM-DD)"
    local ch val col
    read -r -p "Choice: " ch
    case "$ch" in
        1) val=$(choose "Status"   "${STATUSES[@]}");   col=7 ;;
        2) val=$(choose "Category" "${CATEGORIES[@]}"); col=5 ;;
        3) val=$(choose "Priority" "${PRIORITIES[@]}"); col=6 ;;
        4) read -r -p "Date: " val
           grep "^[^|]*|$val" "$DB_FILE" | print_table; return ;;
        *) warn "Invalid choice"; return ;;
    esac
    awk -F'|' -v c="$col" -v v="$val" '$c == v' "$DB_FILE" | print_table
}

search_ui() {              # grep with case-insensitive fixed string
    local key
    read -r -p "Keyword to search (name, description, staff...): " key
    [ -z "$key" ] && return
    grep -iF -- "$key" "$DB_FILE" | print_table
}

update_ui() {
    local id new remark
    read -r -p "Complaint ID: " id
    id=${id^^}
    get_record "$id" >/dev/null || { error "Not found"; return; }
    show_record "$(get_record "$id")"
    new=$(choose "New status" "${STATUSES[@]}")
    read -r -p "Remarks: " remark
    update_status "$id" "$new" "$remark"
}

assign_ui() {
    local id staff
    read -r -p "Complaint ID: " id
    id=${id^^}
    read -r -p "Assign to (staff name): " staff
    assign_complaint "$id" "$staff"
    # an Open complaint that gets assigned moves to In-Progress automatically
    if [ "$(get_record "$id" | cut -d'|' -f7)" = "Open" ]; then
        update_status "$id" "In-Progress" "Auto: work started after assignment"
    fi
}

report_ui() {              # awk-based statistics
    local total
    total=$(wc -l < "$DB_FILE")
    echo "${BOLD}${CYAN}========== CRTS REPORT  ($(date '+%d-%m-%Y %H:%M')) ==========${RESET}"
    echo "Total complaints: $total"
    [ "$total" -eq 0 ] && return
    echo; echo "${BOLD}By status:${RESET}"
    cut -d'|' -f7 "$DB_FILE" | sort | uniq -c | sort -rn | \
        awk -v t="$total" '{ printf "  %-12s %4d  (%5.1f%%)  ", $2, $1, $1*100/t; for(i=0;i<$1*30/t;i++) printf "#"; print "" }'
    echo; echo "${BOLD}By category:${RESET}"
    awk -F'|' '{ c[$5]++ } END { for (k in c) printf "  %-12s %4d\n", k, c[k] }' "$DB_FILE" | sort -k2 -rn
    echo; echo "${BOLD}Pending by priority (Open + In-Progress):${RESET}"
    awk -F'|' '$7=="Open" || $7=="In-Progress" { p[$6]++ }
               END { split("Critical High Medium Low", o, " ");
                     for (i=1;i<=4;i++) printf "  %-10s %4d\n", o[i], p[o[i]]+0 }' "$DB_FILE"
    echo; echo "${BOLD}Workload by staff:${RESET}"
    awk -F'|' '$8 != "Unassigned" { s[$8]++ } END { for (k in s) printf "  %-15s %3d\n", k, s[k] }' "$DB_FILE"
    local rate
    rate=$(awk -F'|' '$7=="Resolved"||$7=="Closed"{r++} END{ printf "%.1f", r*100/NR }' "$DB_FILE")
    echo; echo "Resolution rate: ${GREEN}${rate}%${RESET}"
    overdue_report
}

overdue_report() {         # open complaints older than N days (date arithmetic)
    local days=${1:-3} now
    now=$(date +%s)
    echo; echo "${BOLD}${RED}Overdue (Open/In-Progress for more than $days days):${RESET}"
    local found=0 id date pri status
    while IFS='|' read -r id date _ _ _ pri status _; do
        if [ "$status" = "Open" ] || [ "$status" = "In-Progress" ]; then
            local filed age
            filed=$(date -d "$date" +%s 2>/dev/null) || continue
            age=$(( (now - filed) / 86400 ))
            if [ $age -gt "$days" ]; then
                printf "  %s  %-8s  %-11s  %d days old\n" "$id" "$pri" "$status" "$age"
                found=$((found + 1))
            fi
        fi
    done < "$DB_FILE"
    [ $found -eq 0 ] && echo "  None - all complaints are within the time limit."
}

export_ui() {              # sed converts '|' records into CSV
    local out="$EXPORT_DIR/complaints_$(date +%Y%m%d_%H%M%S).csv"
    {
        echo "ID,Date,Login,Name,Category,Priority,Status,Assigned,Description,Updated"
        sed 's/"/""/g; s/^/"/; s/|/","/g; s/$/"/' "$DB_FILE"
    } > "$out"
    chmod 640 "$out"
    info "Exported $(wc -l < "$DB_FILE") records to ${out#$CRTS_HOME/}"
    log_msg EXPORT "$out"
}

archive_ui() {             # move Closed complaints to a monthly archive file
    local arch="$ARCHIVE_DIR/closed_$(date +%Y_%m).db" n
    n=$(grep -c '|Closed|' "$DB_FILE")
    [ "$n" -eq 0 ] && { info "No closed complaints to archive."; return; }
    _do_archive() {
        grep '|Closed|' "$DB_FILE" >> "$arch"
        TMP_FILE=$(mktemp "$DATA_DIR/.tmp.XXXXXX")
        grep -v '|Closed|' "$DB_FILE" > "$TMP_FILE"
        cat "$TMP_FILE" > "$DB_FILE"; rm -f "$TMP_FILE"; TMP_FILE=""
    }
    with_lock _do_archive
    info "$n closed complaint(s) moved to ${arch#$CRTS_HOME/}"
    log_msg ARCHIVE "$n records -> $arch"
    refresh_shm
}

backup_ui() {
    local f="$BACKUP_DIR/crts_backup_$(date +%Y%m%d_%H%M%S).tar.gz"
    tar -czf "$f" -C "$CRTS_HOME" data config logs 2>/dev/null
    chmod 600 "$f"
    ln -sf "$(basename "$f")" "$BACKUP_DIR/latest.tar.gz"      # soft link to newest
    info "Backup created: ${f#$CRTS_HOME/} ($(du -h "$f" | cut -f1))"
    ls -l "$BACKUP_DIR" | tail -n 5
    log_msg BACKUP "$f"
}

server_ui() {              # week 12: process management
    while true; do
        echo "${BOLD}== Server / Process Control ==${RESET}"
        echo " 1) Start FIFO queue server (background)"
        echo " 2) Stop FIFO queue server (kill)"
        echo " 3) Start socket server (port ${CRTS_PORT:-5050})"
        echo " 4) Stop socket server"
        echo " 5) Show CRTS processes (ps)"
        echo " 0) Back"
        read -r -p "Choice: " c
        case "$c" in
            1) "$CRTS_HOME/server/fifo_server.sh" start ;;
            2) "$CRTS_HOME/server/fifo_server.sh" stop ;;
            3) if [ -x "$BIN_DIR/sock_server" ]; then
                   if [ -f "$SOCK_PID" ] && kill -0 "$(cat "$SOCK_PID")" 2>/dev/null; then
                       warn "Socket server already running (PID $(cat "$SOCK_PID"))"
                   else
                       nohup "$BIN_DIR/sock_server" "${CRTS_PORT:-5050}" >> "$LOG_DIR/sock_server.log" 2>&1 &
                       echo $! > "$SOCK_PID"
                       info "Socket server started, PID $!"
                   fi
               else warn "Compile C modules first (make -C c)"; fi ;;
            4) if [ -f "$SOCK_PID" ] && kill "$(cat "$SOCK_PID")" 2>/dev/null; then
                   info "Socket server stopped"; rm -f "$SOCK_PID"
               else warn "Socket server not running"; fi ;;
            5) ps -eo pid,ppid,user,stat,etime,cmd | grep -E 'PID|fifo_server|sock_server' | grep -v grep ;;
            0) return ;;
            *) warn "Invalid choice" ;;
        esac
    done
}

change_pass_ui() {
    local p1 p2
    read -r -s -p "New password: " p1; echo
    read -r -s -p "Confirm     : " p2; echo
    if [ -z "$p1" ] || [ "$p1" != "$p2" ]; then error "Passwords empty or different"; return; fi
    printf "%s" "$p1" | sha256sum | awk '{print $1}' > "$ADMIN_CONF"
    chmod 600 "$ADMIN_CONF"
    info "Password changed"; log_msg SECURITY "Admin password changed"
}

admin_menu() {
    admin_login || return
    while true; do
        clear 2>/dev/null
        cat <<EOF
${BOLD}${BLUE}==================== ADMIN PANEL ====================${RESET}
  1) View all complaints        8) Export to CSV
  2) Filter complaints          9) Archive closed complaints
  3) Search by keyword         10) Backup data (tar)
  4) Update status             11) Server & process control
  5) Assign to staff           12) Live statistics (shared memory)
  6) Reports & statistics      13) View activity log
  7) Complaint history         14) Change admin password
  0) Logout
${BOLD}${BLUE}=====================================================${RESET}
EOF
        read -r -p "Choice: " ch
        case "$ch" in
            1)  print_table < "$DB_FILE" ;;
            2)  filter_ui ;;
            3)  search_ui ;;
            4)  update_ui ;;
            5)  assign_ui ;;
            6)  report_ui ;;
            7)  read -r -p "Complaint ID: " id; show_history "${id^^}" ;;
            8)  export_ui ;;
            9)  archive_ui ;;
            10) backup_ui ;;
            11) server_ui ;;
            12) if [ -x "$SHM_BIN" ]; then refresh_shm; "$SHM_BIN" show
                else warn "Compile C modules first (make -C c)"; fi ;;
            13) tail -n 20 "$LOG_FILE" ;;
            14) change_pass_ui ;;
            0)  log_msg LOGIN "Admin logout"; return ;;
            *)  warn "Invalid choice" ;;
        esac
        pause
    done
}

# =====================================================================
#  Help (here document) and entry point
# =====================================================================

usage() {
    cat <<'EOF'
Complaint Registration and Tracking System (CRTS)

Usage:
  ./crts.sh                         start the interactive menu
  ./crts.sh add LOGIN NAME CATEGORY PRIORITY "DESCRIPTION"
  ./crts.sh status COMPLAINT-ID     show one complaint and its history
  ./crts.sh stats                   short statistics
  ./crts.sh help                    this help

Categories : Electrical Plumbing Network Hostel Academic Canteen Transport Other
Priorities : Low Medium High Critical
Debugging  : CRTS_DEBUG=1 ./crts.sh   or   bash -x ./crts.sh
EOF
}

main_menu() {
    while true; do
        clear 2>/dev/null
        cat <<EOF
${BOLD}${CYAN}=========================================================
     COMPLAINT REGISTRATION AND TRACKING SYSTEM (CRTS)
=========================================================${RESET}
  User: $(whoami)   Terminal: $(tty 2>/dev/null | sed 's|/dev/||')   $(date '+%d-%m-%Y %H:%M')

  1) Register a complaint
  2) Track complaint status
  3) View my complaints
  4) Admin login
  5) System / session information
  6) Help
  0) Exit
EOF
        read -r -p "Enter your choice: " choice
        case "$choice" in
            1) register_ui ;;
            2) track_ui ;;
            3) my_complaints_ui ;;
            4) admin_menu; continue ;;
            5) system_info_ui ;;
            6) usage ;;
            0) echo "Thank you for using CRTS."; exit 0 ;;
            *) warn "Invalid choice '$choice'" ;;
        esac
        pause
    done
}

require_setup

case "$1" in
    "")       main_menu ;;
    add)      [ $# -eq 6 ] || { usage; exit 1; }
              add_complaint "$2" "$3" "$4" "$5" "$6" ;;
    status)   line=$(get_record "${2^^}") || { error "Complaint '$2' not found"; exit 1; }
              show_record "$line"; show_history "${2^^}" ;;
    stats)    awk -F'|' '{ s[$7]++ } END { printf "Total=%d", NR; for (k in s) printf "  %s=%d", k, s[k]; print "" }' "$DB_FILE" ;;
    update)   update_status "${2^^}" "$3" "$4" ;;            # used by scripts/tests
    help|-h|--help) usage ;;
    *)        error "Unknown command '$1'"; usage; exit 1 ;;
esac

