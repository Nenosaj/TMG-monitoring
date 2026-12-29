#!/usr/bin/env bash
set -euo pipefail
app=$1
root=$(mktemp -d)
container="recovery-${root##*.}"
trap 'docker rm -fv "$container" >/dev/null 2>&1 || true; sudo rm -rf -- "$root"' EXIT
mkdir -p "$root"/{live,backup,restored}
case "$app" in
  network-monitor) port=4070; check=/api/aliases; marker=synthetic-monitor; target=/app/server/data ;;
  bandwidth-report-live) port=3000; check=/roster; marker=synthetic-roster; target=/app/roster.json ;;
  zk-attendance) port=5050; check=/api/aliases; marker=synthetic-attendance; target=/app/data ;;
  *) exit 2 ;;
esac

start() {
  local dir=$1 mounted=$1
  if [[ "$app" == bandwidth-report-live ]]; then mounted="$dir/roster.json"; fi
  if [[ "$app" == network-monitor ]]; then sudo chown -R 1000:1000 "$dir"; fi
  docker run -d --name "$container" --network none \
    --mount "type=bind,source=$mounted,target=$target" tmg-candidate:ci >/dev/null
}

request() {
  local path=$1 method=${2:-GET} data=${3:-}
  if [[ "$app" == zk-attendance ]]; then
    docker exec "$container" python -c '
import sys, urllib.request
url, method, data = sys.argv[1:]
request = urllib.request.Request(url, data.encode() if data else None, {"Content-Type": "application/json"}, method=method)
with urllib.request.urlopen(request, timeout=3) as response:
    print(response.read().decode())
' "http://127.0.0.1:$port$path" "$method" "$data"
  else
    docker exec "$container" node -e '
const [url, method, body] = process.argv.slice(1);
fetch(url,{method,body:body||undefined,headers:{"Content-Type":"application/json"},signal:AbortSignal.timeout(3000)})
  .then(r=>{if (!r.ok) process.exit(1); return r.text()})
  .then(text=>console.log(text)).catch(()=>process.exit(1));
' "http://127.0.0.1:$port$path" "$method" "$data"
  fi
}

ready() {
  for attempt in {1..25}; do
    if request "$check" > "$root/response" 2>/dev/null; then return; fi
    test "$attempt" -lt 25
    sleep 1
  done
}

if [[ "$app" == bandwidth-report-live ]]; then
  printf '{"192.0.2.10":"synthetic-roster"}\n' > "$root/live/roster.json"
fi
start "$root/live"
ready
case "$app" in
  network-monitor) request /api/aliases POST '{"ip":"192.0.2.10","name":"synthetic-monitor"}' >/dev/null ;;
  zk-attendance) request /api/aliases/123 PUT '{"display_name":"synthetic-attendance"}' >/dev/null ;;
esac
request "$check" > "$root/response"
grep -Fq "$marker" "$root/response"
docker rm -fv "$container" >/dev/null
sudo chown -R "$(id -u):$(id -g)" "$root/live"

python3 - "$root" "$app" <<'PY'
import pathlib, shutil, sqlite3, sys

root = pathlib.Path(sys.argv[1])
app = sys.argv[2]
for source in sorted((root / "live").iterdir()):
    if source.name.endswith(("-wal", "-shm")):
        continue
    target = root / "backup" / source.name
    if source.suffix in (".db", ".sqlite3"):
        with sqlite3.connect(source) as current, sqlite3.connect(target) as backup:
            current.backup(backup)
            assert backup.execute("PRAGMA integrity_check").fetchone() == ("ok",)
            if app == "zk-attendance":
                assert backup.execute("SELECT count(*) FROM attendance").fetchone() == (0,)
    else:
        shutil.copyfile(source, target)
PY
(cd "$root/backup"; sha256sum -- * > "$root/SHA256SUMS"; sha256sum -c "$root/SHA256SUMS")
cp "$root/backup/"* "$root/restored/"
(cd "$root/restored"; sha256sum -c "$root/SHA256SUMS")
start "$root/restored"
ready
grep -Fq "$marker" "$root/response"
echo 'Recovered the fixture from verified backup in a replacement container using isolated storage.'
