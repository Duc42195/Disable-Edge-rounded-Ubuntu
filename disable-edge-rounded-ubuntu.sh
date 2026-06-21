\#!/usr/bin/env bash
set -euo pipefail

# disable-edge-rounded-ubuntu.sh
# Copies system .desktop to user local, inserts the disable-rounded-corners flag
# into all Exec lines that launch Edge, updates desktop database, and optionally
# restarts Edge using the .desktop entry so Exec is honored.
#
# Toggle verbose/debug output by setting DEBUG=true (detailed logs).
# If DEBUG is not true, the script prints only concise summary lines.

# === Configuration ===
SYSTEM_DESKTOP="/usr/share/applications/microsoft-edge.desktop"
LOCAL_DIR="$HOME/.local/share/applications"
LOCAL_DESKTOP="$LOCAL_DIR/microsoft-edge.desktop"
BACKUP_DIR="$HOME/.local/share/applications/backup-$(date +%Y%m%d%H%M%S)"
FLAG="--disable-features=msFeatureGroupNewLookAndFeelHoldout"
EDGE_BIN_CANDIDATES=("/usr/bin/microsoft-edge-stable" "/usr/bin/microsoft-edge" "/opt/microsoft/msedge/msedge")

# Set DEBUG=true for verbose output, or DEBUG=false (or unset) for concise summary only
DEBUG=${DEBUG:-false}

# === Logging helpers ===
log_debug() {
  if [ "${DEBUG}" = "true" ]; then
    printf '%s\n' "$*"
  fi
}
log_info() {
  # Always print in verbose mode; in concise mode we may suppress some info.
  if [ "${DEBUG}" = "true" ]; then
    printf '%s\n' "$*"
  fi
}
log_summary() {
  # Print summary lines regardless of DEBUG=false; in DEBUG=true we also print them
  printf '%s\n' "$*"
}

# Helper to show current Edge processes and their cmdline (verbose)
show_edge_cmdlines_verbose() {
  if [ "${DEBUG}" = "true" ]; then
    echo "Current Edge processes and cmdline:"
    for pid in $(pgrep -f 'microsoft-edge|msedge' || true); do
      echo "PID $pid:"
      if [ -r "/proc/$pid/cmdline" ]; then
        tr '\0' ' ' < "/proc/$pid/cmdline"
        echo
      else
        echo "  cannot read /proc/$pid/cmdline"
      fi
      echo "----"
    done
  fi
}

# Helper to show current Edge processes and their cmdline (concise summary)
show_edge_cmdlines_summary() {
  # Only used in concise mode to show the final verification lines if needed
  for pid in $(pgrep -f 'microsoft-edge|msedge' || true); do
    if [ -r "/proc/$pid/cmdline" ]; then
      tr '\0' ' ' < "/proc/$pid/cmdline"
      echo
    fi
  done
}

# === Ensure system desktop exists ===
if [ ! -f "$SYSTEM_DESKTOP" ]; then
  echo "Error: cannot find $SYSTEM_DESKTOP. Is Edge installed from deb package or different path?"
  exit 1
fi

# === Prepare local dir and backup existing local desktop if present ===
mkdir -p "$LOCAL_DIR"
if [ -f "$LOCAL_DESKTOP" ]; then
  mkdir -p "$BACKUP_DIR"
  cp -a "$LOCAL_DESKTOP" "$BACKUP_DIR/"
  log_debug "Backed up existing local .desktop to $BACKUP_DIR/"
fi

# === Copy system .desktop to local (overwrite) ===
cp -f "$SYSTEM_DESKTOP" "$LOCAL_DESKTOP"
# Summary line (always printed)
log_summary "Copied $SYSTEM_DESKTOP -> $LOCAL_DESKTOP"
log_debug "Copied $SYSTEM_DESKTOP -> $LOCAL_DESKTOP (detailed)"

# === Insert flag into Exec lines that call known Edge binaries ===
# Keep any trailing args like %U or --inprivate. Avoid duplicate flags.
sed -i -E "
s|^(Exec=)(/usr/bin/microsoft-edge-stable)([[:space:]].*)?|\1\2 ${FLAG}\3|g;
s|^(Exec=)(/usr/bin/microsoft-edge)([[:space:]].*)?|\1\2 ${FLAG}\3|g;
s|^(Exec=)(/opt/microsoft/msedge/msedge)([[:space:]].*)?|\1\2 ${FLAG}\3|g;
" "$LOCAL_DESKTOP"

# Also handle cases where Exec uses just 'microsoft-edge' (no absolute path)
sed -i -E "
s|^(Exec=)(microsoft-edge-stable)([[:space:]].*)?|\1\2 ${FLAG}\3|g;
s|^(Exec=)(microsoft-edge)([[:space:]].*)?|\1\2 ${FLAG}\3|g;
" "$LOCAL_DESKTOP"

# Remove duplicate occurrences of the flag if any
sed -i -E "s|(${FLAG}[[:space:]]+)+|${FLAG} |g" "$LOCAL_DESKTOP"

# Summary line for updated Exec
log_summary "Updated Exec lines in $LOCAL_DESKTOP"
log_debug "Updated Exec lines in $LOCAL_DESKTOP (detailed). File content:"
log_debug "$(sed -n '1,200p' "$LOCAL_DESKTOP")"

# === Validate desktop file if tool available ===
if command -v desktop-file-validate >/dev/null 2>&1; then
  if desktop-file-validate "$LOCAL_DESKTOP"; then
    # Print "desktop-file-validate OK" as summary
    log_summary "desktop-file-validate OK"
    log_debug "desktop-file-validate OK for $LOCAL_DESKTOP"
  else
    echo "Warning: desktop-file-validate reported problems with $LOCAL_DESKTOP"
    echo "Showing file content for inspection:"
    sed -n '1,200p' "$LOCAL_DESKTOP"
  fi
else
  log_debug "desktop-file-validate not found, skipping validation"
fi

# === Update desktop database for local applications if tool available ===
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database "$LOCAL_DIR" || true
  # Summary line
  log_summary "Updated desktop database for $LOCAL_DIR"
  log_debug "update-desktop-database $LOCAL_DIR executed"
else
  log_debug "update-desktop-database not found, skipping"
fi

# === Determine desktop entry id (basename without .desktop) ===
DESKTOP_ID="$(basename "$LOCAL_DESKTOP")"
DESKTOP_ID="${DESKTOP_ID%.desktop}"

# === Ask user whether to restart Edge now ===
read -r -p "Restart Microsoft Edge now to apply changes? (y/N): " REPLY
if [[ "$REPLY" =~ ^[Yy]$ ]]; then
  # Print stopping message (summary and verbose)
  log_summary "Stopping all Edge processes..."
  log_debug "Stopping all Edge processes (detailed)"

  # Try graceful stop first
  pkill -f 'microsoft-edge-stable' || true
  pkill -f 'microsoft-edge' || true
  pkill -f 'msedge' || true
  sleep 1

  # If any remain, escalate
  if pgrep -f 'microsoft-edge|msedge' >/dev/null 2>&1; then
    # Summary line for forced kill
    log_summary "Some Edge processes still running, forcing kill..."
    log_debug "Some Edge processes still running, forcing kill (detailed)"
    pkill -9 -f 'microsoft-edge|msedge' || true
    sleep 1
  fi

  # Confirm stopped
  if pgrep -f 'microsoft-edge|msedge' >/dev/null 2>&1; then
    echo "Warning: could not stop all Edge processes. You may need to logout or reboot."
    show_edge_cmdlines_verbose
    log_debug "Attempting to start Edge via desktop entry anyway..."
  else
    log_summary "All Edge processes stopped."
    log_debug "All Edge processes stopped (detailed)"
  fi

  # Start Edge using the desktop entry so Exec line (with flag) is used
  STARTED=false
  if command -v gtk-launch >/dev/null 2>&1; then
    gtk-launch "$DESKTOP_ID" >/dev/null 2>&1 &
    STARTED=true
    log_summary "Started Edge via gtk-launch (uses .desktop Exec)."
    log_debug "Started Edge via gtk-launch $DESKTOP_ID"
  elif command -v gio >/dev/null 2>&1; then
    # Try application:// scheme first
    if gio open "application://$DESKTOP_ID" >/dev/null 2>&1; then
      STARTED=true
      log_summary "Started Edge via gio open application://$DESKTOP_ID (uses .desktop Exec)."
      log_debug "Started Edge via gio open application://$DESKTOP_ID"
    else
      # fallback to opening the .desktop file itself
      gio open "$LOCAL_DESKTOP" >/dev/null 2>&1 &
      STARTED=true
      log_summary "Started Edge via gio open $LOCAL_DESKTOP (uses .desktop Exec)."
      log_debug "Started Edge via gio open $LOCAL_DESKTOP"
    fi
  fi

  # Fallback: parse Exec line from .desktop and run it (removing desktop placeholders)
  if ! $STARTED; then
    log_debug "gtk-launch/gio not available or failed, parsing Exec line and running it directly."
    exec_line="$(grep -m1 '^Exec=' "$LOCAL_DESKTOP" | sed 's/^Exec=//')"
    if [ -z "$exec_line" ]; then
      echo "Could not find Exec line in $LOCAL_DESKTOP. Please start Edge manually."
    else
      # remove desktop placeholders like %U %u %F %f %k
      exec_cmd="$(echo "$exec_line" | sed -E 's/%[UufFkK]//g' | xargs)"
      # If exec_cmd is empty after stripping, abort
      if [ -z "$exec_cmd" ]; then
        echo "Parsed Exec command is empty after removing placeholders. Start Edge manually."
      else
        nohup $exec_cmd >/dev/null 2>&1 &
        log_summary "Started Edge using parsed Exec: $exec_cmd"
        log_debug "Started Edge using parsed Exec: $exec_cmd"
      fi
    fi
  fi

  # Wait a moment and show cmdline of new Edge processes
  sleep 1
  if [ "${DEBUG}" = "true" ]; then
    show_edge_cmdlines_verbose
  else
    # In concise mode show only the cmdline lines (no extra labels)
    show_edge_cmdlines_summary
  fi

  log_debug "If the cmdline above contains the flag ${FLAG} then changes applied."
else
  # When not restarting, print concise guidance or verbose guidance
  if [ "${DEBUG}" = "true" ]; then
    echo "Changes saved. They will be applied when you next start Microsoft Edge (via menu/launcher)."
    echo "You can test now by running: gtk-launch $DESKTOP_ID  (or open Edge from the application menu)."
  else
    # concise summary lines to match user's requested minimal output
    log_summary "Changes saved. They will be applied when you next start Microsoft Edge (via menu/launcher)."
    log_summary "You can test now by running: gtk-launch $DESKTOP_ID  (or open Edge from the application menu)."
  fi
fi

exit 0
