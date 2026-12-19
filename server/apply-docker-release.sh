#!/usr/bin/env bash
set -eu
umask 022
upload=$1
image=$2
platform=$3
release_id=$4
cd /srv/beatpeck
test -s .env || { echo 'Create /srv/beatpeck/.env before deployment.' >&2; exit 1; }
chmod 600 .env
exec 9>.deploy.lock
flock -x 9
install -d -m 0750 -o 10001 -g 10001 data uploads logs
overrides=()
if [ -f /srv/beatpeck/compose.override.yaml ]; then
    overrides=(-f /srv/beatpeck/compose.override.yaml)
fi
compose() { docker compose --env-file /srv/beatpeck/.env -p beatpeck -f compose.yaml "${overrides[@]}" "$@"; }
docker compose --env-file /srv/beatpeck/.env -p beatpeck -f "$upload/compose.yaml" "${overrides[@]}" config -q
old_image=$(docker image inspect --format '{{.Id}}' beatpeck-server:deployed 2>/dev/null || true)
if [ -f "$upload/Dockerfile" ]; then
    build_options=(--pull --tag "$image")
    if [ -n "$platform" ]; then build_options+=(--platform "$platform"); fi
    docker build "${build_options[@]}" "$upload"
elif [ -z "$old_image" ]; then
    echo 'First deployment requires -FullImage.' >&2
    exit 1
fi
install -d -m 0755 objects releases
if [ -f "$upload/objects.tar" ]; then
    mkdir "$upload/objects"
    tar -xf "$upload/objects.tar" -C "$upload/objects"
    for object in "$upload/objects/"*; do
        hash=${object##*/}
        [[ $hash =~ ^[0-9a-f]{64}$ ]]
        printf '%s  %s\n' "$hash" "$object" | sha256sum -c --status
        if [ ! -f "objects/$hash" ]; then
            # Install atomically on the object store filesystem.
            install -m 0644 "$object" "objects/.$hash"
            mv -fT "objects/.$hash" "objects/$hash"
        fi
    done
    rm -f -- "$upload/objects/"*
    rmdir -- "$upload/objects"
fi
release="releases/$release_id"
mkdir -m 0755 "$release"
while IFS=$'\t' read -r hash path; do
    [[ $hash =~ ^[0-9a-f]{64}$ ]]
    [[ $path =~ ^[A-Za-z0-9_.$+@/-]+$ && $path != /* && /$path/ != */../* && /$path/ != */./* ]]
    test -f "objects/$hash"
    mkdir -p -- "$(dirname "$release/$path")"
    ln -- "objects/$hash" "$release/$path"
done < "$upload/manifest.tsv"
test -f "$release/org/springframework/boot/loader/launch/JarLauncher.class"
test -f "$release/META-INF/MANIFEST.MF"
previous_release=$(readlink current || true)
backup=$(mktemp -d /srv/beatpeck/.deploy.XXXXXXXX)
if [ -f compose.yaml ]; then cp -p compose.yaml "$backup/"; fi
install -m 0644 "$upload/compose.yaml" "$backup/new.yaml"

rollback() {
    status=$?
    trap - EXIT
    if [ "$status" -ne 0 ]; then
        echo 'Deployment failed. Restoring previous deployment.' >&2
        if ! restore; then
            echo "Rollback failed. Backup retained at $backup." >&2
            exit "$status"
        fi
    fi
    rm -f -- "$backup/compose.yaml" "$backup/current" "$backup/new.yaml"
    rmdir -- "$backup"
    exit "$status"
}
restore() {
    if [ -n "$old_image" ]; then docker tag "$old_image" beatpeck-server:deployed || return 1; fi
    if [ -n "$previous_release" ]; then
        ln -s "$previous_release" "$backup/current" &&
            mv -fT "$backup/current" current || return 1
    else
        rm -f -- current || return 1
    fi
    if [ -f "$backup/compose.yaml" ] && [ -n "$old_image" ]; then
        cp -p "$backup/compose.yaml" "$backup/new.yaml" &&
            mv -fT "$backup/new.yaml" compose.yaml || return 1
        compose up -d --force-recreate --wait --wait-timeout 120 || return 1
        echo 'Previous deployment is healthy.' >&2
    else
        if [ -f compose.yaml ]; then compose rm -sf api || return 1; fi
        rm -f -- compose.yaml || return 1
    fi
}
trap rollback EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
if [ -f "$upload/Dockerfile" ]; then docker tag "$image" beatpeck-server:deployed; fi
ln -s "$release" "$backup/current"
mv -fT "$backup/current" current
mv -fT "$backup/new.yaml" compose.yaml
compose up -d --force-recreate --wait --wait-timeout 120
trap - INT TERM
compose ps || true
