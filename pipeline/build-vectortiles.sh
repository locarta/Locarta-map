#!/usr/bin/env bash
# Build vector tiles using Planetiler
# Requires: SOURCE_PBF set by source script
# Produces: PMTILES_OUTPUT, metadata

set -euo pipefail

[[ -n "${PIPELINE_DIR:-}" ]] || { echo "ERROR: PIPELINE_DIR not set" >&2; exit 1; }
[[ -n "${SCRATCH_ROOT:-}" ]] || { echo "ERROR: SCRATCH_ROOT not set" >&2; exit 1; }

source "${PIPELINE_DIR}/build-common.sh"

SCHEMA_PATH="${PIPELINE_DIR}/planetiler/locarta.yml"
PMTILES_OUTPUT="${OUTPUT_DIR}/${PMTILES_FILENAME}"
MANIFEST_OUTPUT="${OUTPUT_DIR}/build-manifest.json"
PMTILES_HEADER_JSON="${OUTPUT_DIR}/pmtiles-header.json"
PMTILES_METADATA_JSON="${OUTPUT_DIR}/pmtiles-metadata.json"
WATER_POLYGONS_URL="${WATER_POLYGONS_URL:-https://osmdata.openstreetmap.de/download/water-polygons-split-3857.zip}"
WATER_POLYGONS_PATH="${WATER_POLYGONS_PATH:-${DATA_DIR}/sources/water-polygons-split-3857.zip}"

ACTIVE_SCHEMA_PATH="${SCHEMA_PATH}"
EFFECTIVE_MIN_ZOOM="${MIN_ZOOM:-0}"
SCRATCH_DIR=""
VECTOR_BUILD_START_TS=""

# ============================================================================
# Schema Preparation
# ============================================================================

prepare_active_schema() {
  ACTIVE_SCHEMA_PATH="${SCHEMA_PATH}"
  if [[ "${INCLUDE_COASTLINE}" == "1" ]]; then
    return
  fi

  log "Preparing schema without coastline"
  ACTIVE_SCHEMA_PATH="${SCRATCH_DIR}/locarta.no-coastline.yml"
  
  python3 - <<'PY' "${SCHEMA_PATH}" "${ACTIVE_SCHEMA_PATH}"
import sys

source_path, output_path = sys.argv[1:]
skip_markers = {
    "# coastline:start": "# coastline:end",
    "# coastline-example:start": "# coastline-example:end",
}

lines_out = []
skip_until = None
with open(source_path, "r", encoding="utf-8") as src:
    for raw_line in src:
        marker = raw_line.strip()
        if skip_until is not None:
            if marker == skip_until:
                skip_until = None
            continue
        if marker in skip_markers:
            skip_until = skip_markers[marker]
            continue
        lines_out.append(raw_line)

if skip_until is not None:
    raise SystemExit(f"Unclosed schema marker: {skip_until}")

with open(output_path, "w", encoding="utf-8") as out:
    out.writelines(lines_out)
PY
}

verify_schema_examples() {
  local verify_output
  verify_output="$(mktemp "${SCRATCH_DIR%/}/schema-verify.XXXXXX")"
  if ! run_planetiler verify "${ACTIVE_SCHEMA_PATH}" 2>&1 | tee "${verify_output}"; then
    return 1
  fi
  if grep -Eq '(^|[[:space:]])FAIL([[:space:]]|$)|[0-9]+ failed' "${verify_output}"; then
    echo "ERROR: Planetiler schema examples failed" >&2
    return 1
  fi
}

# ============================================================================
# Data Preparation
# ============================================================================

download_or_cache_water_polygons() {
  mkdir -p "$(dirname "${WATER_POLYGONS_PATH}")"
  
  if [[ ! -s "${WATER_POLYGONS_PATH}" ]]; then
    log "Downloading water polygons"
    download_file "${WATER_POLYGONS_URL}" "${WATER_POLYGONS_PATH}.tmp"
    mv "${WATER_POLYGONS_PATH}.tmp" "${WATER_POLYGONS_PATH}"
  else
    log "Using cached water polygons"
  fi
}

prepare_source_pbf() {
  if [[ ! -s "${SOURCE_PBF}" ]]; then
    echo "ERROR: Source PBF missing or empty: ${SOURCE_PBF}" >&2
    return 1
  fi

  if [[ -z "${BBOX}" ]]; then
    return
  fi

  require_cmd osmium
  log "Clipping to bbox: ${BBOX}"
  local clipped="${SCRATCH_DIR}/clipped.osm.pbf"
  osmium extract -f pbf -b "${BBOX}" -s smart -o "${clipped}.tmp" "${SOURCE_PBF}"
  mv "${clipped}.tmp" "${clipped}"
  SOURCE_PBF="${clipped}"
}

# ============================================================================
# Planetiler Build
# ============================================================================

build_pmtiles() {
  local -a args=(
    generate-custom
    --schema="${ACTIVE_SCHEMA_PATH}"
    --output="${PMTILES_OUTPUT}"
    --force
    --tmpdir="${SCRATCH_DIR}/planetiler-tmp"
    --osm_url="${OSM_PBF_URL}"
    --osm_local_path="${SOURCE_PBF}"
    --water_polygons_url="${WATER_POLYGONS_URL}"
    --water_polygons_local_path="${WATER_POLYGONS_PATH}"
    --minzoom="${EFFECTIVE_MIN_ZOOM}"
    --maxzoom="${MAX_ZOOM}"
  )

  if [[ -n "${PLANETILER_THREADS:-}" ]]; then
    args+=("--threads=${PLANETILER_THREADS}")
  fi
  if [[ -n "${PLANETILER_PROCESS_THREADS:-}" ]]; then
    args+=("--process_threads=${PLANETILER_PROCESS_THREADS}")
  fi

  log "Building PMTiles..."
  run_planetiler "${args[@]}"
}

# ============================================================================
# Validation & Output
# ============================================================================

validate_and_publish() {
  ensure_go_pmtiles || return 1
  require_cmd python3

  if [[ ! -s "${PMTILES_OUTPUT}" ]]; then
    echo "ERROR: PMTiles output missing or empty: ${PMTILES_OUTPUT}" >&2
    return 1
  fi

  log "Extracting PMTiles metadata"
  "${PMTILES_BIN}" show --metadata "${PMTILES_OUTPUT}" > "${PMTILES_METADATA_JSON}"

  log "Validating PMTiles"
  verify_pmtiles_archive "${PMTILES_OUTPUT}"

  log "Extracting PMTiles header"
  write_pmtiles_header_json "${PMTILES_OUTPUT}" "${PMTILES_HEADER_JSON}"

  emit_manifest
  
  log "OK: PMTiles ready: ${PMTILES_OUTPUT}"
}

emit_manifest() {
  local ended_at elapsed_sec output_size
  ended_at="$(date +%s)"
  elapsed_sec=$((ended_at - VECTOR_BUILD_START_TS))
  output_size="$(python3 - <<'PY' "${PMTILES_OUTPUT}"
import os
import sys
print(os.path.getsize(sys.argv[1]))
PY
)"

  python3 - <<'PY' \
    "${MANIFEST_OUTPUT}" \
    "${PMTILES_OUTPUT}" \
    "${SOURCE_PBF}" \
    "${BUILD_SCOPE}" \
    "${OSM_EXTRACT:-}" \
    "${OSM_REGIONS:-}" \
    "${BBOX:-}" \
    "${INCLUDE_COASTLINE}" \
    "${MIN_ZOOM}" \
    "${MAX_ZOOM}" \
    "${SELECTED_RUNTIME}" \
    "${PMTILES_VERSION}" \
    "${output_size}" \
    "${elapsed_sec}"
import json
import sys
from datetime import datetime, timezone

(
    out_path,
    pmtiles_path,
    source_pbf,
    build_scope,
    osm_extract,
    osm_regions,
    bbox,
    include_coastline,
    min_zoom,
    max_zoom,
    runtime,
    pmtiles_version,
    output_bytes,
    elapsed_seconds,
) = sys.argv[1:]

regions = [region for region in osm_regions.split() if region]
manifest = {
    "generated_at_utc": datetime.now(timezone.utc).isoformat(),
    "workflow": "planetiler-basemap",
    "runtime": runtime,
    "input": {
        "source_pbf": source_pbf,
        "scope": build_scope,
        "osm_extract": None if regions else (osm_extract or None),
        "osm_regions": regions,
        "bbox": bbox or None,
    },
    "config": {
        "include_coastline": include_coastline == "1",
        "zoom": {"min": int(min_zoom), "max": int(max_zoom)},
    },
    "output": {
        "pmtiles_path": pmtiles_path,
        "pmtiles_version": pmtiles_version,
        "pmtiles_bytes": int(output_bytes),
        "elapsed_seconds": int(elapsed_seconds),
    },
}

with open(out_path, "w", encoding="utf-8") as f:
    json.dump(manifest, f, indent=2)
PY
}

cleanup_scratch() {
  local exit_code="$1"
  if [[ -z "${SCRATCH_DIR}" || ! -d "${SCRATCH_DIR}" ]]; then
    return
  fi
  if [[ "${KEEP_INTERMEDIATES}" == "1" ]]; then
    log "Keeping scratch: ${SCRATCH_DIR}"
    return
  fi
  log "Cleaning scratch"
  # Fix permissions first (planetiler may create read-only files)
  chmod -R u+w "${SCRATCH_DIR}" 2>/dev/null || true
  rm -rf "${SCRATCH_DIR}" 2>/dev/null || true
  SCRATCH_DIR=""
}

# ============================================================================
# Main Entry Point
# ============================================================================

build_vectortiles() {
  log_section "Building Vector Tiles"
  VECTOR_BUILD_START_TS="$(date +%s)"
  
  # Ensure output and scratch directories exist
  mkdir -p "${OUTPUT_DIR}" "${SCRATCH_ROOT}"
  
  SCRATCH_DIR="$(mktemp -d "${SCRATCH_ROOT%/}/vectortiles-scratch.XXXXXX")"
  trap "cleanup_scratch \"\$?\"" EXIT
  
  run_stage "Prepare Schema" prepare_active_schema
  run_stage "Verify Schema" verify_schema_examples
  run_stage "Download Water Polygons" download_or_cache_water_polygons
  run_stage "Prepare Source PBF" prepare_source_pbf
  run_stage "Build PMTiles" build_pmtiles
  run_stage "Validate & Publish Output" validate_and_publish
  if [[ "${KEEP_INTERMEDIATES}" != "1" ]]; then
    cleanup_scratch 0
  fi
}
