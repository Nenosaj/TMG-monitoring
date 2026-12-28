#!/usr/bin/env bash
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
version=0.77.0
curl --proto '=https' --tlsv1.2 --fail --silent --show-error --location \
  "https://github.com/aquasecurity/trivy/releases/download/v$version/trivy_${version}_Linux-64bit.tar.gz" \
  -o "$work/trivy.tar.gz"
printf '%s  %s\n' 'c9504e6ff8184b91e8e7266c84ad8538f76347f1e5488e07cb083855883cd9a6' "$work/trivy.tar.gz" |
  sha256sum --check --status
tar -xzf "$work/trivy.tar.gz" -C "$work" trivy
mkdir "$work/source"
git archive HEAD | tar -xf - -C "$work/source"
if ! "$work/trivy" fs --scanners secret --format json --output "$work/secrets.json" --exit-code 1 "$work/source"; then
  echo 'Source secret scan failed. Review findings in an authorized restricted environment.' >&2
  exit 1
fi
build_args=()
if [[ "$1" == snipe-it ]]; then build_args+=(--build-arg "TMG_SOURCE_COMMIT=$GITHUB_SHA"); fi
docker build --platform linux/amd64 --tag tmg-candidate:ci --label "org.opencontainers.image.revision=$GITHUB_SHA" "${build_args[@]}" .
test "$(docker image inspect --format '{{.Os}}/{{.Architecture}}' tmg-candidate:ci)" = linux/amd64
bash .github/tmg/smoke.sh "$1"
scan_failed=0
"$work/trivy" fs --scanners vuln --include-dev-deps --severity HIGH,CRITICAL --exit-code 1 "$work/source" || scan_failed=1
if ! "$work/trivy" image --scanners vuln,secret --severity HIGH,CRITICAL --format json \
   --output "$work/image.json" --exit-code 1 tmg-candidate:ci; then
  if test -s "$work/image.json"; then
    jq '[.Results[]?.Vulnerabilities[]? | {VulnerabilityID,PkgName,InstalledVersion,FixedVersion,Severity}]' "$work/image.json"
  fi
  echo 'Image scan failed or requires review. Secret results are withheld from public logs.' >&2
  scan_failed=1
fi
exit "$scan_failed"
