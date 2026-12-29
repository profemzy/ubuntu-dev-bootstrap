# shellcheck shell=bash
# Shared by core.sh and user.sh. The calling program reads these two lines, so their wording is fixed: see
# docs/INTERFACE.md. Print them only after the fact, with absolute paths.
say_backed_up() { printf 'Backed up %s to %s\n' "$1" "$2"; }
say_created() { printf 'Created %s\n' "$1"; }
