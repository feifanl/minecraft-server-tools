#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

SERVER_DIR="${SERVER_DIR:-$HOME/my_server}"
BACKUP_DIR="${BACKUP_DIR:-$SERVER_DIR/backups}"
TMUX_SESSION="${TMUX_SESSION:-mc}"
KEEP="${KEEP-2}"

if [[ ! $KEEP =~ ^[0-9]{1,9}$ ]] || (( 10#$KEEP == 0 )); then
    echo "KEEP must be a positive decimal integer of at most nine digits." >&2
    exit 1
fi
KEEP=$((10#$KEEP))

exec 9>>"$SERVER_DIR/.backup.lock"
if ! flock -n 9; then
    echo "Cannot acquire backup lock in $SERVER_DIR." >&2
    exit 1
fi

worlds=()
for world in world world_nether world_the_end; do
    [[ -d "$SERVER_DIR/$world" ]] && worlds+=("$world")
done
if (( ! ${#worlds[@]} )); then
    echo "No world directories found in $SERVER_DIR." >&2
    exit 1
fi

mkdir -p -- "$BACKUP_DIR"
archive="$BACKUP_DIR/world-$(date +%Y%m%d-%H%M%S).tar.gz"
staging=
save_state=cold

mc_cmd() {
    tmux send-keys -t "$TMUX_SESSION" "$1" Enter
}

cleanup() {
    local status=$?
    trap '' HUP INT QUIT TERM PIPE
    if [[ $save_state == pausing_or_paused ]] && ! mc_cmd "save-on"; then
        echo "Failed to re-enable autosave. Run save-on in the server console." >&2
        status=1
    fi
    if [[ -n $staging ]]; then
        rm -f -- "$staging" || status=1
    fi
    if [[ $save_state != cold ]]; then
        if (( status == 0 )); then
            mc_cmd "say Backup complete." || true
        else
            mc_cmd "say Backup failed." || true
        fi
    fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 131' QUIT
trap 'exit 141' PIPE
trap 'exit 143' TERM

staging=$(mktemp -- "$BACKUP_DIR/.world-XXXXXXXX")
if tmux has-session -t "$TMUX_SESSION" 2>/dev/null; then
    mc_cmd "say Backup starting."
    save_state=pausing_or_paused
    mc_cmd "save-off"
    mc_cmd "save-all flush"
    sleep 10
else
    echo "tmux session '$TMUX_SESSION' not running. Taking cold backup."
fi

tar -czf "$staging" -C "$SERVER_DIR" "${worlds[@]}"
if [[ $save_state == pausing_or_paused ]]; then
    mc_cmd "save-on"
    save_state=resumed
fi
tar -tzf "$staging" >/dev/null
ln -T -- "$staging" "$archive"
echo "Backup written: $archive"

oldest_first=()
for file in "$BACKUP_DIR"/world-*.tar.gz; do
    [[ $file != "$archive" && -f $file && ! -L $file ]] || continue
    [[ ${file##*/} =~ ^world-[0-9]{8}-[0-9]{6}\.tar\.gz$ ]] || continue
    oldest_first+=("$file")
done
for ((i=0; i <= ${#oldest_first[@]} - KEEP; i++)); do
    rm -- "${oldest_first[i]}"
    echo "Pruned: ${oldest_first[i]}"
done
