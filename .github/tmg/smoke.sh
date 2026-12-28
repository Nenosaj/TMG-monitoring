#!/usr/bin/env bash
set -euo pipefail
case "$1" in
  itoms)
    docker run --rm --network none --entrypoint /bin/sh tmg-candidate:ci \
      -ec 'test -x /usr/local/bin/itoms; test -s /opt/itoms/web/index.html; test -d /opt/itoms/migrations'
    exit
    ;;
  snipe-it)
    docker run --rm --network none --entrypoint /bin/sh tmg-candidate:ci \
      -ec 'test "$(readlink /var/www/html/public/uploads)" = /var/lib/snipeit/data/uploads; test -f /var/www/html/vendor/autoload.php'
    exit
    ;;
  network-monitor) port=4070; endpoint=/health ;;
  bandwidth-report-live) port=3000; endpoint=/ ;;
  zk-attendance) port=5050; endpoint=/api/devices ;;
  *) exit 2 ;;
esac
container=$(docker run -d --publish "127.0.0.1::$port" tmg-candidate:ci)
trap 'docker rm -f -v "$container" >/dev/null' EXIT
address=$(docker port "$container" "$port/tcp")
for attempt in {1..30}; do
  if curl --silent --fail --max-time 2 "http://$address$endpoint" >/dev/null; then exit 0; fi
  sleep 1
done
echo 'Isolated image smoke check failed.' >&2
exit 1
