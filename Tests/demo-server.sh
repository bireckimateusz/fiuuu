#!/bin/sh
# Starts the SFTP server the interface tests browse, with sample files in a new folder.
# usage: demo-server.sh FOLDER, with FIUUU_TEST_PYTHON pointing at a Python that has asyncssh
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
root="$1"
mkdir -p "$root/server/mecze/2026-12-20 Legia - Lech" "$root/server/mecze/2026-12-13 Raków - Jagiellonia" \
  "$root/server/archiwum/2025" "$root/server/archiwum/2024" "$root/server/public_html/css" "$root/mac/Ekstraklasa"
match="$root/server/mecze/2026-12-20 Legia - Lech"
for number in 4041 4044 4052 4063 4071; do head -c $((number * 700)) /dev/urandom > "$match/BIR_$number.jpg"; done
for number in 5101 5102 5107 5115; do head -c $((number * 500)) /dev/urandom > "$root/mac/Ekstraklasa/BIR_$number.jpg"; done
printf 'BIR_4041.jpg  81. minuta, gol na 2:1\nBIR_4052.jpg  radość po bramce\n' > "$match/opisy.txt"
echo 'starsza wersja' > "$root/server/archiwum/2024/BIR_5115.jpg"
echo '<h1>Mecze</h1>' > "$root/server/public_html/index.html"
echo 'Options -Indexes' > "$root/server/public_html/.htaccess"
echo 'body { margin: 0 }' > "$root/server/public_html/css/site.css"
ssh-keygen -q -t ed25519 -N '' -C '' -f "$root/host_key"
"${FIUUU_TEST_PYTHON:-python3}" "$here/core/tests/servers/sftp_server.py" "$root/server" "$root/host_key" password > "$root/port" 2> "$root/server.log" &
while [ ! -s "$root/port" ]; do sleep 0.2; done
echo "DEMO_SERVER=127.0.0.1:$(cat "$root/port")"
echo "DEMO_FINGERPRINT=$(ssh-keygen -lf "$root/host_key.pub" | cut -d' ' -f2)"
echo "DEMO_FOLDER=$root/mac/Ekstraklasa"
