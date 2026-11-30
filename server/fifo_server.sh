#!/bin/bash
# =====================================================================
#  server/fifo_server.sh  -  Complaint queue server using a NAMED PIPE
#  (Week 13: pipes and FIFOs for inter-process communication)
#
#  Clients write one request per line into run/crts.fifo:
#     ADD|login|name|category|priority|description|reply_fifo
#     STATUS|complaint-id|reply_fifo
#     PING|reply_fifo
#  The server answers on the client's private reply FIFO.
#
#  Usage:  fifo_server.sh start | stop | status | run (foreground)
# =====================================================================

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
source "$SCRIPT_DIR/../lib/common.sh"
CRTS="$CRTS_HOME/crts.sh"

reply() {                  # reply FIFO MESSAGE  (never block for long)
    local fifo="$1"; shift
    [ -p "$fifo" ] || return
    timeout 3 bash -c 'printf "%s\n" "$1" > "$2"' _ "$*" "$fifo" 2>/dev/null
}

handle() {
    local line="$1" cmd
    cmd=${line%%|*}
    case "$cmd" in
        ADD)
            IFS='|' read -r _ login name cat pri desc rfifo <<< "$line"
            local out
            if out=$("$CRTS" add "$login" "$name" "$cat" "$pri" "$desc" 2>&1); then
                reply "$rfifo" "OK $out"
            else
                reply "$rfifo" "FAIL $(echo "$out" | sed 's/\x1b\[[0-9;]*m//g' | head -1)"
            fi ;;
        STATUS)
            IFS='|' read -r _ id rfifo <<< "$line"
            local rec
            if rec=$(grep -m1 "^${id^^}|" "$DB_FILE"); then
                reply "$rfifo" "OK $(echo "$rec" | cut -d'|' -f1,5,6,7,8)"
            else
                reply "$rfifo" "FAIL not found"
            fi ;;
        PING)
            IFS='|' read -r _ rfifo <<< "$line"
            reply "$rfifo" "PONG from PID $$" ;;
        *)  log_msg FIFO "Ignored malformed request: ${line:0:60}" ;;
    esac
}

run_server() {
    [ -p "$FIFO_PATH" ] || mkfifo -m 622 "$FIFO_PATH"      # anyone may write, only owner reads
    echo $$ > "$SERVER_PID"
    trap 'log_msg FIFO "Server stopping (PID $$)"; rm -f "$FIFO_PATH" "$SERVER_PID"; exit 0' INT TERM
    trap 'log_msg FIFO "Reload requested (SIGHUP) - nothing to reload"' HUP
    log_msg FIFO "Server started (PID $$) on $FIFO_PATH"
    exec 3<> "$FIFO_PATH"            # open read+write so the pipe never reaches EOF
    while true; do
        if read -r -t 1 line <&3; then
            [ -n "$line" ] && handle "$line"
        fi
    done
}

case "$1" in
    start)
        require_setup
        if [ -f "$SERVER_PID" ] && kill -0 "$(cat "$SERVER_PID")" 2>/dev/null; then
            warn "FIFO server already running (PID $(cat "$SERVER_PID"))"; exit 0
        fi
        nohup "$0" run >> "$LOG_DIR/fifo_server.log" 2>&1 &
        sleep 0.5
        info "FIFO server started in background, PID $(cat "$SERVER_PID" 2>/dev/null || echo $!)"
        ;;
    stop)
        if [ -f "$SERVER_PID" ] && kill "$(cat "$SERVER_PID")" 2>/dev/null; then
            info "FIFO server stopped"
        else
            warn "FIFO server is not running"; rm -f "$SERVER_PID"
        fi ;;
    status)
        if [ -f "$SERVER_PID" ] && kill -0 "$(cat "$SERVER_PID")" 2>/dev/null; then
            info "Running, PID $(cat "$SERVER_PID")"; ps -o pid,stat,etime,cmd -p "$(cat "$SERVER_PID")"
        else
            warn "Not running"
        fi ;;
    run) require_setup; run_server ;;
    *)   echo "Usage: $0 {start|stop|status|run}"; exit 1 ;;
esac
