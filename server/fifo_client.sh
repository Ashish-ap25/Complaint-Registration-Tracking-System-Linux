#!/bin/bash
# =====================================================================
#  server/fifo_client.sh  -  Sends a request to the FIFO queue server
#
#  ./fifo_client.sh ping
#  ./fifo_client.sh add <login> <name> <category> <priority> "<description>"
#  ./fifo_client.sh status <COMPLAINT-ID>
# =====================================================================

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
source "$SCRIPT_DIR/../lib/common.sh"

[ -p "$FIFO_PATH" ] || { error "Server not running (no $FIFO_PATH). Start: server/fifo_server.sh start"; exit 1; }

REPLY_FIFO=$(mktemp -u "/tmp/crts_reply.$$.XXXX")
mkfifo -m 600 "$REPLY_FIFO"
trap 'rm -f "$REPLY_FIFO"' EXIT INT TERM

case "$1" in
    ping)   req="PING|$REPLY_FIFO" ;;
    add)    [ $# -eq 6 ] || { echo "Usage: $0 add login name category priority \"description\""; exit 1; }
            req="ADD|$(sanitize "$2")|$(sanitize "$3")|$(sanitize "$4")|$(sanitize "$5")|$(sanitize "$6")|$REPLY_FIFO" ;;
    status) [ -n "$2" ] || { echo "Usage: $0 status ID"; exit 1; }
            req="STATUS|$(sanitize "$2")|$REPLY_FIFO" ;;
    *)      echo "Usage: $0 {ping|add|status}"; exit 1 ;;
esac

exec 4<> "$REPLY_FIFO"                           # open reply pipe first (does not block)
timeout 3 bash -c 'echo "$1" > "$2"' _ "$req" "$FIFO_PATH" \
    || { error "Server not reading the pipe (stale FIFO?)"; exit 1; }   # write request into the named pipe
if read -r -t 5 answer <&4; then                 # wait (max 5 s) for the server's answer
    echo "Server: $answer"
else
    error "No reply from server within 5 seconds"; exit 1
fi

