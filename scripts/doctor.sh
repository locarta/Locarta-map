#!/usr/bin/env bash
set -euo pipefail

missing=0

check_cmd() {
  local name="$1"
  local hint="$2"

  if command -v "${name}" >/dev/null 2>&1; then
    printf 'OK: %-12s %s\n' "${name}" "$(command -v "${name}")"
  else
    printf 'MISSING %-12s %s\n' "${name}" "${hint}"
    missing=1
  fi
}

check_any() {
  local label="$1"
  local first="$2"
  local second="$3"
  local hint="$4"

  if command -v "${first}" >/dev/null 2>&1; then
    printf 'OK: %-12s %s\n' "${label}" "$(command -v "${first}")"
  elif command -v "${second}" >/dev/null 2>&1; then
    printf 'OK: %-12s %s\n' "${label}" "$(command -v "${second}")"
  else
    printf 'MISSING %-12s %s\n' "${label}" "${hint}"
    missing=1
  fi
}

check_runtime() {
  if command -v docker >/dev/null 2>&1; then
    printf 'OK: %-12s %s\n' "runtime" "docker"
  elif command -v java >/dev/null 2>&1; then
    printf 'OK: %-12s %s\n' "runtime" "java"
  else
    printf 'MISSING %-12s %s\n' "runtime" "Install Docker or Java 21+ for Planetiler."
    missing=1
  fi
}

echo "Locarta PMTiles doctor"
echo
printf 'OS: %s / %s\n' "$(uname -s)" "$(uname -m)"
echo

check_cmd bash "Install Bash. On Windows, use WSL2 or Git Bash."
check_cmd node "Install Node.js 20+."
check_cmd npm "Install npm."
check_cmd python3 "Install Python 3."
check_any "download" curl wget "Install curl or wget."
check_cmd osmium "Install osmium-tool."
check_runtime

echo
if [[ "${missing}" == "0" ]]; then
  echo "All required tools were found."
else
  echo "One or more required tools are missing."
  exit 1
fi
