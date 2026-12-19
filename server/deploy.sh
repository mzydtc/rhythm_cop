#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 ]]; then
  echo "Usage: bash server/deploy.sh <built Spring Boot jar>" >&2
  exit 2
fi

jar=$1
deploy_dir=${BEATPECK_DEPLOY_DIR:-/opt/beatpeck}
service=${BEATPECK_SERVICE:-beatpeck.service}
health_url=${BEATPECK_HEALTH_URL:-http://127.0.0.1:8080/healthz}
active_jar=$deploy_dir/beatpeck-server.jar

[[ -f "$jar" && -s "$jar" ]] || { echo "JAR missing or empty: $jar" >&2; exit 2; }
if [[ $(systemctl show --property=LoadState --value -- "$service") != loaded ]]; then
  echo "systemd unit is not loaded: $service" >&2
  exit 2
fi
mkdir -p -- "$deploy_dir"
exec 9>"$deploy_dir/.deploy.lock"
flock -n 9 || { echo "Another deployment is running." >&2; exit 1; }

staging=$(mktemp -d -- "$deploy_dir/.deploy.XXXXXXXX")
activated=0

wait_for_health() {
  for ((attempt = 0; attempt < 30; attempt++)); do
    if systemctl is-active --quiet -- "$service" &&
      curl --fail --silent --max-time 2 --output /dev/null -- "$health_url"; then
      return 0
    fi
    sleep 1
  done
  return 1
}

cleanup() {
  local result=$?
  trap - EXIT
  if (( result != 0 && activated )); then
    if [[ -f "$staging/previous.jar" ]]; then
      echo "Deployment failed. Restoring previous JAR." >&2
      if ! mv -fT -- "$staging/previous.jar" "$active_jar" ||
        ! systemctl restart -- "$service" || ! wait_for_health; then
        echo "Rollback failed. Check journalctl -u $service and $staging." >&2
        exit "$result"
      fi
    else
      echo "First deployment failed. Stopping $service." >&2
      if ! systemctl stop -- "$service" || ! rm -f -- "$active_jar"; then
        echo "Cleanup failed. Check journalctl -u $service and $staging." >&2
        exit "$result"
      fi
    fi
  fi
  rm -f -- "$staging/new.jar" "$staging/previous.jar"
  rmdir -- "$staging"
  exit "$result"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

install -m 0644 -- "$jar" "$staging/new.jar"
if [[ -f "$active_jar" ]]; then
  cp -p -- "$active_jar" "$staging/previous.jar"
fi
mv -fT -- "$staging/new.jar" "$active_jar"
activated=1
systemctl restart -- "$service"
if ! wait_for_health; then
  echo "Health check failed: $health_url" >&2
  exit 1
fi
echo "Deployment healthy: $service ($health_url)"
