#!/usr/bin/env bash
set -euo pipefail
umask 077

[[ $EUID -eq 0 ]] || { echo 'Run this installer as root.' >&2; exit 1; }
for tool in docker flock tar sha256sum; do
    command -v "$tool" >/dev/null || { echo "Missing command: $tool" >&2; exit 1; }
done
docker info >/dev/null
docker compose version >/dev/null

package=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
for name in Dockerfile .dockerignore compose.yaml manifest.tsv objects.tar; do
    cp -- "$package/$name" "$stage/$name"
done

install -d -m 0755 /srv/beatpeck
(
    flock -x 9
    if [[ ! -e /srv/beatpeck/.env ]]; then
        command -v openssl >/dev/null || { echo 'Missing command: openssl' >&2; exit 1; }
        password=$(openssl rand -hex 24)
        mfa_key=$(openssl rand -hex 32)
        bootstrap_token=$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=')
        (
            set -o noclobber
            printf 'RHYTHM_ADMIN_PASSWORD=%s\nRHYTHM_MFA_KEY=%s\nRHYTHM_MFA_BOOTSTRAP_TOKEN=%s\n' \
                "$password" "$mfa_key" "$bootstrap_token" > /srv/beatpeck/.env
        )
        echo 'Initial administrator credentials created in /srv/beatpeck/.env (root only).'
    fi
) 9>/srv/beatpeck/.deploy.lock

release_id=$(cat /proc/sys/kernel/random/uuid)
bash "$package/apply-docker-release.sh" "$stage" "beatpeck-server:$release_id" "" "$release_id"
echo 'Deployment healthy. Local API: http://127.0.0.1:18083/healthz'
