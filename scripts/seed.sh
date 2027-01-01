#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"
(( $# == 1 )) || fail "Usage: scripts/seed.sh small|dev|full"

case "$1" in
    small) lab_psql < sql/small-fixture.sql ;;
    dev|full) lab_psql -v "mode=$1" < sql/generate-history.sql ;;
    *) fail "Usage: scripts/seed.sh small|dev|full" ;;
esac
