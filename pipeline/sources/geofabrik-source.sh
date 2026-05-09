#!/usr/bin/env bash
# Download and prepare Geofabrik data (single or multiple regions)
# Sets: SOURCE_PBF

set -euo pipefail

[[ -n "${PIPELINE_DIR:-}" ]] || { echo "ERROR: PIPELINE_DIR not set" >&2; exit 1; }
[[ -n "${DATA_DIR:-}" ]] || { echo "ERROR: DATA_DIR not set" >&2; exit 1; }

source "${PIPELINE_DIR}/build-common.sh"

OSM_EXTRACT="${OSM_EXTRACT:-north-america/us/texas}"
OSM_REGIONS="${OSM_REGIONS:-}"
GEOFABRIK_BASE_URL="${GEOFABRIK_BASE_URL:-https://download.geofabrik.de}"
GEOFABRIK_CACHE_DIR="${GEOFABRIK_CACHE_DIR:-${DATA_DIR}/sources/geofabrik}"
REFRESH_GEOFABRIK="${REFRESH_GEOFABRIK:-0}"
ENABLE_TAG_FILTER="${ENABLE_TAG_FILTER:-0}"
OSM_SHARD_DIR="${OSM_SHARD_DIR:-${GEOFABRIK_CACHE_DIR}}"
FILTER_CACHE_SUFFIX="map-filter-v3"

SOURCE_PBF=""
declare -a OSM_REGIONS_LIST=()

# ============================================================================
# Validation
# ============================================================================

validate_osm_config() {
  if [[ -n "${OSM_REGIONS}" ]]; then
    read -r -a OSM_REGIONS_LIST <<< "${OSM_REGIONS}"
    if [[ "${#OSM_REGIONS_LIST[@]}" -eq 0 ]]; then
      echo "ERROR: OSM_REGIONS specified but empty after parsing" >&2
      return 1
    fi
  elif [[ -n "${OSM_EXTRACT}" ]]; then
    # Single extract mode
    OSM_REGIONS_LIST=()
  else
    echo "ERROR: Must specify either OSM_EXTRACT or OSM_REGIONS" >&2
    return 1
  fi
}

should_filter_before_merge() {
  [[ -n "${OSM_REGIONS}" && "${ENABLE_TAG_FILTER}" == "1" && -z "${BBOX}" ]]
}

geofabrik_region_path() {
  local region="$1"

  if [[ -z "${region}" || "${region}" == /* || "${region}" == *".."* ]]; then
    echo "ERROR: Invalid Geofabrik region: ${region}" >&2
    return 1
  fi

  printf '%s/%s.osm.pbf\n' "${OSM_SHARD_DIR%/}" "${region}"
}

geofabrik_region_url() {
  local region="$1"

  if [[ -z "${OSM_REGIONS}" && "${region}" == "${OSM_EXTRACT}" && -n "${OSM_PBF_URL:-}" ]]; then
    printf '%s\n' "${OSM_PBF_URL}"
    return
  fi

  printf '%s/%s-latest.osm.pbf\n' "${GEOFABRIK_BASE_URL%/}" "${region}"
}

geofabrik_cache_matches() {
  local local_path="$1"
  local region="$2"
  local url="$3"
  local manifest_path="${local_path}.source.json"

  [[ -s "${local_path}" && -s "${manifest_path}" ]] || return 1

  python3 - <<'PY' "${manifest_path}" "${region}" "${url}"
import json
import sys

manifest_path, expected_region, expected_url = sys.argv[1:]

try:
    with open(manifest_path, "r", encoding="utf-8") as f:
        manifest = json.load(f)
except (FileNotFoundError, json.JSONDecodeError):
    raise SystemExit(1)

source = manifest.get("source") or {}
if source.get("region") != expected_region or source.get("url") != expected_url:
    raise SystemExit(1)
PY
}

write_geofabrik_source_manifest() {
  local local_path="$1"
  local region="$2"
  local url="$3"

  python3 - <<'PY' "${local_path}.source.json" "${local_path}" "${region}" "${url}"
import json
import os
import sys
from datetime import datetime, timezone

manifest_path, local_path, region, url = sys.argv[1:]
manifest = {
    "generated_at_utc": datetime.now(timezone.utc).isoformat(),
    "source": {
        "provider": "geofabrik",
        "region": region,
        "url": url,
    },
    "cache": {
        "path": local_path,
        "bytes": os.path.getsize(local_path),
    },
}

with open(manifest_path, "w", encoding="utf-8") as f:
    json.dump(manifest, f, indent=2)
PY
}

verify_geofabrik_fileinfo() {
  local local_path="$1"

  require_cmd osmium
  log "Validating Geofabrik PBF: ${local_path}"
  osmium fileinfo "${local_path}" >/dev/null
}

download_or_cache_geofabrik_region() {
  local region="$1"
  local local_path="$2"
  local url="$3"
  local tmp_path="${local_path}.tmp.osm.pbf"

  require_cmd python3
  mkdir -p "$(dirname "${local_path}")"

  if [[ "${REFRESH_GEOFABRIK}" != "1" ]] && geofabrik_cache_matches "${local_path}" "${region}" "${url}"; then
    log "Using cached Geofabrik extract (${region}): ${local_path}"
    return
  fi

  if [[ "${REFRESH_GEOFABRIK}" == "1" ]]; then
    log "REFRESH_GEOFABRIK=1; downloading fresh Geofabrik extract: ${region}"
  elif [[ -s "${local_path}" ]]; then
    log "Cached Geofabrik extract metadata does not match ${region}; refreshing ${local_path}"
  else
    log "Downloading Geofabrik extract: ${region}"
  fi

  download_file "${url}" "${tmp_path}"
  verify_geofabrik_fileinfo "${tmp_path}"
  mv "${tmp_path}" "${local_path}"
  write_geofabrik_source_manifest "${local_path}" "${region}" "${url}"
}

# ============================================================================
# Filtering
# ============================================================================

filter_pbf() {
  local input_path="$1"
  local output_path="$2"

  require_cmd osmium

  log "Filtering features from $(basename "${input_path}")"
  
  local -a filters=(
    # Roads
    "w/highway=motorway"
    "w/highway=motorway_link"
    "w/highway=trunk"
    "w/highway=trunk_link"
    "w/highway=primary"
    "w/highway=primary_link"
    "w/highway=secondary"
    "w/highway=secondary_link"
    "w/highway=tertiary"
    "w/highway=tertiary_link"
    "w/highway=residential"
    "w/highway=living_street"
    "w/highway=unclassified"
    # Waterways
    "w/waterway=river"
    "w/waterway=canal"
    "w/waterway=brook"
    "w/waterway=ditch"
    "w/waterway=drain"
    "w/waterway=stream"
    # Water
    "wr/natural=water"
    "wr/natural=bay"
    "wr/water=basin"
    "wr/water=canal"
    "wr/water=dock"
    "wr/water=harbour"
    "wr/water=harbor"
    "wr/water=lagoon"
    "wr/water=lake"
    "wr/water=moat"
    "wr/water=oxbow"
    "wr/water=pond"
    "wr/water=reservoir"
    "wr/water=river"
    "wr/waterway=riverbank"
    "wr/landuse=reservoir"
    # Buildings
    "wr/building"
    # Railway
    "w/railway=rail"
    # Parks for the landuse layer
    "wr/leisure=park"
  )

  if [[ "${INCLUDE_COASTLINE}" == "1" ]]; then
    filters+=("w/natural=coastline")
  fi

  osmium tags-filter \
    -o "${output_path}" \
    -O \
    -t \
    "${input_path}" \
    "${filters[@]}"
}

# ============================================================================
# Single Extract Download
# ============================================================================

download_single_extract() {
  local url
  local local_path

  url="$(geofabrik_region_url "${OSM_EXTRACT}")"
  local_path="$(geofabrik_region_path "${OSM_EXTRACT}")"

  download_or_cache_geofabrik_region "${OSM_EXTRACT}" "${local_path}" "${url}"

  SOURCE_PBF="${local_path}"
  INPUT_PBF="${SOURCE_PBF}"
}

# ============================================================================
# Multi-Region Download & Merge
# ============================================================================

download_or_cache_regions() {
  local -a shard_paths=()
  local region local_path effective_path filtered_path

  mkdir -p "${OSM_SHARD_DIR}"

  for region in "${OSM_REGIONS_LIST[@]}"; do
    local_path="$(geofabrik_region_path "${region}")"
    download_or_cache_geofabrik_region "${region}" "${local_path}" "$(geofabrik_region_url "${region}")"

    effective_path="${local_path}"
    if should_filter_before_merge; then
      filtered_path="${local_path%.osm.pbf}.${FILTER_CACHE_SUFFIX}.osm.pbf"
      if [[ ! -s "${filtered_path}" || "${local_path}" -nt "${filtered_path}" ]]; then
        log "Filtering shard before merge: ${region}"
        filter_pbf "${local_path}" "${filtered_path}.tmp"
        mv "${filtered_path}.tmp" "${filtered_path}"
      else
        log "Using cached filtered shard: ${filtered_path}"
      fi
      effective_path="${filtered_path}"
    fi

    shard_paths+=("${effective_path}")
  done

  if [[ "${#shard_paths[@]}" -eq 1 ]]; then
    SOURCE_PBF="${shard_paths[0]}"
    INPUT_PBF="${SOURCE_PBF}"
    return
  fi

  require_cmd osmium
  local merged="${SCRATCH_ROOT}/merged.osm.pbf"
  mkdir -p "$(dirname "${merged}")"
  
  log "Merging ${#shard_paths[@]} shards"
  osmium merge -o "${merged}.tmp" -O "${shard_paths[@]}"
  mv "${merged}.tmp" "${merged}"
  verify_geofabrik_fileinfo "${merged}"
  SOURCE_PBF="${merged}"
  INPUT_PBF="${SOURCE_PBF}"
}

# ============================================================================
# Main Entry Point
# ============================================================================

download_geofabrik_osm() {
  log_section "Downloading Geofabrik Data"
  
  run_stage "Validate Config" validate_osm_config

  if [[ "${#OSM_REGIONS_LIST[@]}" -eq 0 ]]; then
    run_stage "Download Single Extract" download_single_extract
  else
    run_stage "Download & Merge Regions" download_or_cache_regions
  fi

  log "OK: Geofabrik data ready: ${SOURCE_PBF}"
}
