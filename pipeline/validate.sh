#!/usr/bin/env bash
set -euo pipefail

PIPELINE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ -f "${PIPELINE_DIR}/config.env" ]]; then
  # shellcheck source=./config.env
  source "${PIPELINE_DIR}/config.env"
fi

PMTILES_PATH="${PMTILES_PATH:-${PIPELINE_DIR}/output/${OUTPUT_NAME:-locarta-us-texas-austin.pmtiles}}"
KEEP_INTERMEDIATES="${KEEP_INTERMEDIATES:-0}"

# shellcheck source=./build-common.sh
source "${PIPELINE_DIR}/build-common.sh"

ensure_go_pmtiles
require_cmd python3

if [[ ! -s "${PMTILES_PATH}" ]]; then
  echo "Missing PMTiles file: ${PMTILES_PATH}" >&2
  exit 1
fi

verify_pmtiles_archive "${PMTILES_PATH}"

if ! "${PMTILES_BIN}" show "${PMTILES_PATH}" | sed -n '1,40p'; then
  echo "PMTiles verification passed, but metadata display failed." >&2
fi
