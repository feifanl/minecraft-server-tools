#!/usr/bin/env bash
set -euo pipefail
trap 'echo "Failed at line $LINENO" >&2' ERR
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export script="$(realpath "$(dirname "$0")/../scripts/backup.sh")"
export SERVER_DIR="$tmp/my server" log="$tmp/log" PATH="$tmp:$PATH"
unset KEEP BACKUP_DIR mode cold
dir="$SERVER_DIR/backups"
mkdir -p "$SERVER_DIR/world" "$dir"
echo original > "$SERVER_DIR/world/level.dat"

cat > "$tmp/tmux" <<'EOF'
#!/usr/bin/env bash
echo "${4:-$1}" >> "$log"
if [[ $1 == has-session ]]; then exit "${cold:-0}"; fi
if [[ $4 == save-off && $mode == signal ]]; then kill -TERM "$PPID"; fi
if [[ $4 == save-on && $mode == restore ]]; then exit 1; fi
if [[ $4 == save-off && $mode == race ]]; then
    BACKUP_DIR="$SERVER_DIR/other" mode=child bash "$script" && exit 1
    echo blocked >> "$log"
fi
exit 0
EOF
cat > "$tmp/tar" <<'EOF'
#!/usr/bin/env bash
if [[ $1 == -czf && $mode == corrupt ]]; then echo partial > "$2"; exit 0; fi
if [[ $1 == -czf && $mode == fail ]]; then echo partial > "$2"; exit 1; fi
exec /usr/bin/tar "$@"
EOF
printf '#!/bin/bash\necho 20260203-040506\n' > "$tmp/date"
printf '#!/bin/bash\nexit 0\n' > "$tmp/sleep"
chmod +x "$tmp"/{tmux,tar,date,sleep}

expect_failure() {
    : > "$log"
    if bash "$script" > "$tmp/out" 2>&1; then
        echo "Expected failure" >&2
        exit 1
    fi
    if grep -q 'Backup complete' "$log"; then exit 1; fi
}

old="$dir/world-20240101-000000.tar.gz"
recent="$dir/world-20250101-000000.tar.gz"
new="$dir/world-20260203-040506.tar.gz"
touch "$recent" "$old"
for value in 0 -1 abc 99999999999999999999; do
    KEEP=$value expect_failure
    [[ ! -s $log ]]
done
for failure in fail corrupt signal; do
    KEEP=1 mode=$failure expect_failure
    grep -qx save-on "$log"
    grep -qx 'say Backup failed.' "$log"
    [[ -f $old && -f $recent && $(find "$dir" -mindepth 1 | wc -l) == 2 ]]
done

touch "$dir/world-notes.tar.gz"
ln -s "$recent" "$dir/world-20200101-000000.tar.gz"
: > "$log"
mode=race bash "$script"
grep -qx blocked "$log"
[[ $(grep -cx has-session "$log") == 1 ]]
[[ $(grep '^save-' "$log") == $'save-off\nsave-all flush\nsave-on' ]]
grep -qx 'say Backup complete.' "$log"
[[ ! -e $old && -f $recent && -f $dir/world-notes.tar.gz && -L $dir/world-20200101-000000.tar.gz ]]
[[ $(tar -xOzf "$new" world/level.dat) == original ]]

echo changed > "$SERVER_DIR/world/level.dat"
KEEP=1 expect_failure
[[ -f $recent && $(tar -xOzf "$new" world/level.dat) == original ]]
BACKUP_DIR="$tmp/restore" mode=restore expect_failure
grep -qx save-on "$log"
[[ -z $(ls -A "$tmp/restore") ]]
: > "$log"
mkdir "$tmp/cold"
touch "$tmp/cold/${recent##*/}"
BACKUP_DIR="$tmp/cold" cold=1 KEEP=01 bash "$script"
[[ ! -e $tmp/cold/${recent##*/} ]]
[[ $(cat "$log") == has-session ]]
[[ $(tar -xOzf "$tmp/cold/${new##*/}" world/level.dat) == changed ]]
echo "Backup tests passed."
