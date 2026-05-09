#!/usr/bin/env bash
set -euo pipefail

PIPELINE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "${PIPELINE_DIR}/.." && pwd)"

show_help() {
  cat <<'HELP'
Build a Locarta PMTiles archive from a Geofabrik OSM extract.

USAGE:
  npm run build:tiles

COMMON OVERRIDES:
  OSM_EXTRACT=europe/belgium npm run build:tiles
  OUTPUT_NAME=belgium.pmtiles npm run build:tiles
  BBOX="4.73,52.27,5.08,52.43" npm run build:tiles

The output is written to pipeline/output/<OUTPUT_NAME>.
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

if [[ -f "${PIPELINE_DIR}/config.env" ]]; then
  # shellcheck source=./config.env
  source "${PIPELINE_DIR}/config.env"
fi

BUILD_SCOPE="region"
OSM_REGIONS=""
INCLUDE_COASTLINE="${INCLUDE_COASTLINE:-1}"
ENABLE_TAG_FILTER="${ENABLE_TAG_FILTER:-0}"
REFRESH_GEOFABRIK="${REFRESH_GEOFABRIK:-0}"
KEEP_INTERMEDIATES="${KEEP_INTERMEDIATES:-0}"

DATA_DIR="${DATA_DIR:-${PIPELINE_DIR}/data}"
OUTPUT_DIR="${OUTPUT_DIR:-${PIPELINE_DIR}/output}"
SCRATCH_ROOT="${SCRATCH_ROOT:-${OUTPUT_DIR}}"
GEOFABRIK_CACHE_DIR="${GEOFABRIK_CACHE_DIR:-${DATA_DIR}/sources/geofabrik}"
OSM_SHARD_DIR="${OSM_SHARD_DIR:-${GEOFABRIK_CACHE_DIR}}"
WATER_POLYGONS_PATH="${WATER_POLYGONS_PATH:-${DATA_DIR}/sources/water-polygons-split-3857.zip}"

PMTILES_FILENAME="${OUTPUT_NAME:-locarta-us-texas-austin.pmtiles}"
PMTILES_VERSION="${PMTILES_VERSION:-manual}"
OSM_PBF_URL="${OSM_PBF_URL:-https://download.geofabrik.de/${OSM_EXTRACT}-latest.osm.pbf}"
INPUT_PBF="${INPUT_PBF:-${DATA_DIR}/input.osm.pbf}"
PMTILES_OUTPUT="${OUTPUT_DIR}/${PMTILES_FILENAME}"

# shellcheck source=./build-common.sh
source "${PIPELINE_DIR}/build-common.sh"
# shellcheck source=./sources/geofabrik-source.sh
source "${PIPELINE_DIR}/sources/geofabrik-source.sh"
# shellcheck source=./build-vectortiles.sh
source "${PIPELINE_DIR}/build-vectortiles.sh"

log_section "Locarta PMTiles Build"
log "OSM_EXTRACT=${OSM_EXTRACT}"
log "OUTPUT=${PMTILES_OUTPUT}"

download_geofabrik_osm
build_vectortiles

log ""
log_section "Done"
log "PMTiles: ${PMTILES_OUTPUT}"
