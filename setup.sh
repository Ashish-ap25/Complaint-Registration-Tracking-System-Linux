#!/bin/bash
# =====================================================================
#  setup.sh  -  One-time installer for CRTS
#  Demonstrates: mkdir, touch, chmod, chown, ln (hard & soft),
#                groupadd (as root), make/gcc
#  Usage:  ./setup.sh            normal user
#          sudo ./setup.sh       also creates the 'crtsadmin' group
#          ./setup.sh --reset    wipe data and start again
# =====================================================================

cd "$(dirname "$0")" || exit 1
source ./lib/common.sh

if [ "$1" = "--reset" ]; then
    read -r -p "This deletes ALL complaints. Type YES to continue: " ans
    [ "$ans" = "YES" ] || { info "Reset cancelled."; exit 0; }
    rm -rf "$DATA_DIR" "$LOG_DIR" "$CONF_DIR" "$RUN_DIR" "$EXPORT_DIR"
    info "Old data removed."
fi

echo "${BOLD}== Installing Complaint Registration and Tracking System ==${RESET}"

# 1. Directory structure ----------------------------------------------
for d in "$DATA_DIR" "$ARCHIVE_DIR" "$LOG_DIR" "$CONF_DIR" "$BACKUP_DIR" \
         "$EXPORT_DIR" "$RUN_DIR" "$BIN_DIR"; do
    mkdir -p "$d" && info "Directory ready: ${d#$CRTS_HOME/}"
done

# 2. Data files ------------------------------------------------------
touch "$DB_FILE" "$HISTORY_FILE" "$LOG_FILE" "$LOCK_FILE"
[ -f "$COUNTER_FILE" ] || echo 0 > "$COUNTER_FILE"

# 3. Admin password (stored only as a SHA-256 hash) ------------------
if [ ! -f "$ADMIN_CONF" ]; then
    while true; do
        read -r -s -p "Set admin password: " pass; echo
        read -r -s -p "Confirm password : " pass2; echo
        [ -n "$pass" ] && [ "$pass" = "$pass2" ] && break
        warn "Passwords empty or do not match - try again."
    done
    printf "%s" "$pass" | sha256sum | awk '{print $1}' > "$ADMIN_CONF"
    info "Admin password saved (hashed) in config/admin.conf"
fi

# 4. Permissions (Week 2: chmod) -------------------------------------
chmod 755 setup.sh                                 # rwxr-xr-x  scripts
[ -f crts.sh ] && chmod 755 crts.sh
chmod 755 server/*.sh 2>/dev/null
chmod 644 lib/common.sh                            # rw-r--r--  library
chmod 750 "$DATA_DIR" "$CONF_DIR" "$BACKUP_DIR"    # rwxr-x---  private dirs
chmod 660 "$DB_FILE" "$HISTORY_FILE" "$COUNTER_FILE" "$LOCK_FILE"
chmod 600 "$ADMIN_CONF"                            # rw-------  secret
chmod 640 "$LOG_FILE"
info "Permissions applied (see: ls -l data config)"

# 5. Group ownership (Weeks 2 & 5: groupadd, chown) - root only ------
if [ "$(id -u)" -eq 0 ]; then
    getent group crtsadmin >/dev/null || groupadd crtsadmin
    chown -R root:crtsadmin "$DATA_DIR" "$CONF_DIR" "$LOG_DIR"
    info "Group 'crtsadmin' owns the data."
else
    warn "Not root: skipping groupadd/chown (run with sudo to enable)."
fi

# 6. Links (Week 2: soft and hard links) -----------------------------
ln -sf ../crts.sh "$BIN_DIR/crts"              # soft link: bin/crts -> crts.sh
ln -f "$LOG_FILE" "$LOG_DIR/audit.log"         # hard link: same inode as crts.log
info "Soft link bin/crts and hard link logs/audit.log created"

# 7. Compile the C programs (only if they exist yet) -----------------
if command -v gcc >/dev/null 2>&1 && [ -f c/Makefile ]; then
    make -s -C c && info "C modules compiled into bin/"
else
    warn "C modules not compiled yet (skip for now)."
fi

log_msg SETUP "CRTS installed in $CRTS_HOME"
echo "${GREEN}${BOLD}Setup complete.${RESET} Start with:  ./crts.sh"
