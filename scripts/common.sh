# shellcheck shell=bash
# Shared by start.sh and reset.sh. Let Compose resolve .env as data.
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root"

fail() {
    echo "Error: $*" >&2
    exit 1
}

compose() {
    docker compose --env-file .env -f compose.yaml "$@"
}

command -v docker >/dev/null || fail "Install Docker and start its daemon."
command -v awk >/dev/null || fail "Install awk to check the Compose configuration."
docker compose version >/dev/null || fail "Docker Compose v2 is required."
[[ -r .env && -r compose.yaml ]] || fail "Expected compose.yaml and a readable .env in the repository root."

# Never log resolved configuration (it contains the password). Only return
# the project name used to identify this project's named volume.
project=$(compose config 2>/dev/null | awk '
    /^name: / { project = $2 }
    $1 == "POSTGRES_DB:" && $2 == "postgres_lab" { db = 1 }
    $1 == "POSTGRES_USER:" && NF > 1 && $2 != "\"\"" { user = 1 }
    $1 == "POSTGRES_PASSWORD:" && NF > 1 && $2 != "\"\"" { password = 1 }
    END {
        if (!db || !user || !password || !project) exit 1
        print project
    }
') || fail "Check Compose settings and .env. Set POSTGRES_USER, POSTGRES_PASSWORD and POSTGRES_DB=postgres_lab."

# Use the container's local socket. Do not let a database name become a
# libpq connection string or let inherited PGHOST/PGOPTIONS redirect psql.
lab_psql() {
    compose exec -T postgres sh -eu -c '
        : "${POSTGRES_USER:?Missing POSTGRES_USER}" "${POSTGRES_PASSWORD:?Missing POSTGRES_PASSWORD}"
        case "${POSTGRES_DB:?Missing POSTGRES_DB}" in
            *[!a-zA-Z0-9_]*) echo "Invalid database name" >&2; exit 1 ;;
        esac
        exec env -i PATH="$PATH" psql -X -w -v ON_ERROR_STOP=1 -q \
            -h /var/run/postgresql -U "$POSTGRES_USER" -d "$POSTGRES_DB" "$@"
    ' sh "$@"
}
