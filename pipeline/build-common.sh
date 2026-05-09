#!/usr/bin/env bash
# Shared utilities for pipeline scripts
# Source after config.sh is loaded
# Requires: PIPELINE_DIR, REPO_DIR, DATA_DIR, OUTPUT_DIR, SCRATCH_ROOT

set -euo pipefail

# ============================================================================
# Logging
# ============================================================================

log() {
  echo "[$(date +%H:%M:%S)] $*"
}

log_section() {
  echo ""
  echo "================================================================================"
  echo "=== $*"
  echo "================================================================================"
}

# ============================================================================
# Command Validation
# ============================================================================

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "ERROR: Missing required command: ${1}" >&2
    echo "   Please install it and try again" >&2
    exit 1
  fi
}

has_cmd() {
  command -v "$1" >/dev/null 2>&1
}

download_file() {
  local url="$1"
  local output_path="$2"

  if has_cmd curl; then
    curl -fL "${url}" -o "${output_path}"
  elif has_cmd wget; then
    wget -O "${output_path}" "${url}"
  else
    echo "ERROR: Missing required command: curl or wget" >&2
    return 1
  fi
}

# ============================================================================
# Execution Stages
# ============================================================================

run_stage() {
  local name="$1"
  shift
  local started_at
  started_at="$(date +%s)"
  log "START: ${name}"
  "$@"
  local ended_at
  ended_at="$(date +%s)"
  log "DONE:  ${name} ($((ended_at - started_at))s)"
}

# ============================================================================
# go-pmtiles Management
# ============================================================================

GO_PMTILES_VERSION="${GO_PMTILES_VERSION:-1.30.1}"
PMTILES_BIN="${PMTILES_BIN:-${PIPELINE_DIR}/bin/pmtiles}"
GO_PMTILES_SKIP_DOWNLOAD="${GO_PMTILES_SKIP_DOWNLOAD:-0}"

go_pmtiles_version_ok() {
  [[ -x "${PMTILES_BIN}" ]] && "${PMTILES_BIN}" version 2>/dev/null | grep -qF " ${GO_PMTILES_VERSION}"
}

install_go_pmtiles() {
  local arch os url bin_dir archive_path extracted_bin
  case "$(uname -m)" in
    x86_64|amd64) arch=x86_64 ;;
    aarch64|arm64) arch=arm64 ;;
    *)
      echo "ERROR: go-pmtiles: unsupported CPU: $(uname -m)" >&2
      return 1
      ;;
  esac

  case "$(uname -s)" in
    Linux*) os=Linux ;;
    Darwin*) os=Darwin ;;
    MINGW*|MSYS*|CYGWIN*) os=Windows ;;
    *)
      echo "ERROR: Automatic go-pmtiles install does not support OS: $(uname -s)" >&2
      echo "   Install pmtiles ${GO_PMTILES_VERSION} manually and set GO_PMTILES_SKIP_DOWNLOAD=1" >&2
      return 1
      ;;
  esac

  bin_dir="$(dirname "${PMTILES_BIN}")"
  mkdir -p "${bin_dir}"

  if [[ "${os}" == "Linux" ]]; then
    archive_path="${bin_dir}/go-pmtiles.tar.gz"
    url="https://github.com/protomaps/go-pmtiles/releases/download/v${GO_PMTILES_VERSION}/go-pmtiles_${GO_PMTILES_VERSION}_Linux_${arch}.tar.gz"
    extracted_bin="${bin_dir}/pmtiles"
    log "Installing go-pmtiles ${GO_PMTILES_VERSION} (${os}/${arch}) -> ${PMTILES_BIN}"
    download_file "${url}" "${archive_path}"
    tar -xzf "${archive_path}" -C "${bin_dir}" pmtiles
    rm -f "${archive_path}"
  else
    archive_path="${bin_dir}/go-pmtiles.zip"
    if [[ "${os}" == "Darwin" ]]; then
      url="https://github.com/protomaps/go-pmtiles/releases/download/v${GO_PMTILES_VERSION}/go-pmtiles-${GO_PMTILES_VERSION}_Darwin_${arch}.zip"
    else
      url="https://github.com/protomaps/go-pmtiles/releases/download/v${GO_PMTILES_VERSION}/go-pmtiles_${GO_PMTILES_VERSION}_Windows_${arch}.zip"
    fi
    log "Installing go-pmtiles ${GO_PMTILES_VERSION} (${os}/${arch}) -> ${PMTILES_BIN}"
    download_file "${url}" "${archive_path}"
    python3 - <<'PY' "${archive_path}" "${bin_dir}"
import sys
import zipfile

archive_path, bin_dir = sys.argv[1:]
with zipfile.ZipFile(archive_path) as archive:
    archive.extractall(bin_dir)
PY
    rm -f "${archive_path}"
    if [[ "${os}" == "Windows" && -f "${bin_dir}/pmtiles.exe" ]]; then
      extracted_bin="${bin_dir}/pmtiles.exe"
    else
      extracted_bin="${bin_dir}/pmtiles"
    fi
  fi

  if [[ "${extracted_bin}" != "${PMTILES_BIN}" && -f "${extracted_bin}" ]]; then
    mv -f "${extracted_bin}" "${PMTILES_BIN}"
  fi
  chmod +x "${PMTILES_BIN}" 2>/dev/null || true
}

ensure_go_pmtiles() {
  if [[ "${GO_PMTILES_SKIP_DOWNLOAD}" == "1" ]]; then
    if go_pmtiles_version_ok; then
      return 0
    fi
    if has_cmd pmtiles; then
      PMTILES_BIN="$(command -v pmtiles)"
      if go_pmtiles_version_ok; then
        return 0
      fi
    fi
    echo "ERROR: GO_PMTILES_SKIP_DOWNLOAD=1 but no matching pmtiles ${GO_PMTILES_VERSION}" >&2
    return 1
  fi

  if go_pmtiles_version_ok; then
    return 0
  fi

  install_go_pmtiles
}

# ============================================================================
# Planetiler Runtime
# ============================================================================

PLANETILER_VERSION="${PLANETILER_VERSION:-0.10.2}"
PLANETILER_RUNTIME="${PLANETILER_RUNTIME:-auto}" # auto|java|docker
PLANETILER_IMAGE="${PLANETILER_IMAGE:-ghcr.io/onthegomap/planetiler:${PLANETILER_VERSION}}"
PLANETILER_JAR="${PLANETILER_JAR:-${PIPELINE_DIR}/bin/planetiler.jar}"
PLANETILER_JAVA_OPTS="${PLANETILER_JAVA_OPTS:--Xmx16g}"
SELECTED_RUNTIME=""

detect_planetiler_runtime() {
  if [[ "${PLANETILER_RUNTIME}" == "java" ]]; then
    SELECTED_RUNTIME="java"
    return 0
  elif [[ "${PLANETILER_RUNTIME}" == "docker" ]]; then
    SELECTED_RUNTIME="docker"
    return 0
  fi

  if has_cmd docker; then
    SELECTED_RUNTIME="docker"
  elif has_cmd java; then
    SELECTED_RUNTIME="java"
  else
    echo "ERROR: No Planetiler runtime found (need java or docker)" >&2
    return 1
  fi
}

run_planetiler() {
  local -a args=("$@")

  if [[ -z "${SELECTED_RUNTIME}" ]]; then
    detect_planetiler_runtime || return 1
  fi

  if [[ "${SELECTED_RUNTIME}" == "docker" ]]; then
    docker run --rm \
      --user "$(id -u):$(id -g)" \
      -v "${PIPELINE_DIR}:${PIPELINE_DIR}" \
      -v "${DATA_DIR}:${DATA_DIR}" \
      -v "${OUTPUT_DIR}:${OUTPUT_DIR}" \
      -v "${SCRATCH_ROOT}:${SCRATCH_ROOT}" \
      "${PLANETILER_IMAGE}" \
      "${args[@]}"
  else
    # Java runtime
    require_cmd java
    mkdir -p "$(dirname "${PLANETILER_JAR}")"
    
    # Download jar if missing
    if [[ ! -f "${PLANETILER_JAR}" ]]; then
      log "Downloading Planetiler ${PLANETILER_VERSION}..."
      mkdir -p "$(dirname "${PLANETILER_JAR}")"
      local jar_url="https://github.com/onthegomap/planetiler/releases/download/v${PLANETILER_VERSION}/planetiler.jar"
      download_file "${jar_url}" "${PLANETILER_JAR}.tmp"
      mv "${PLANETILER_JAR}.tmp" "${PLANETILER_JAR}"
    fi

    java ${PLANETILER_JAVA_OPTS} -jar "${PLANETILER_JAR}" "${args[@]}"
  fi
}

# ============================================================================
# File Helpers
# ============================================================================

ensure_dir() {
  mkdir -p "$@"
}

cleanup_on_exit() {
  local exit_code="$?"
  if [[ "${KEEP_INTERMEDIATES}" == "1" ]]; then
    log "Keeping intermediates (KEEP_INTERMEDIATES=1)"
    return
  fi
  # Cleanup performed by individual scripts in their trap handlers
  return "${exit_code}"
}

trap 'cleanup_on_exit' EXIT

write_pmtiles_header_json() {
  local pmtiles_path="$1"
  local output_path="$2"

  if "${PMTILES_BIN}" show --help 2>&1 | grep -q -- '--header-json'; then
    "${PMTILES_BIN}" show --header-json "${pmtiles_path}" > "${output_path}"
    return
  fi

  local show_output="${output_path}.show.txt"
  "${PMTILES_BIN}" show "${pmtiles_path}" > "${show_output}"
  python3 - <<'PY' "${show_output}" "${output_path}"
import json
import re
import sys

show_path, output_path = sys.argv[1:]

def int_value(pattern: str, text: str):
    match = re.search(pattern, text, re.MULTILINE)
    return int(match.group(1)) if match else None

def float_pair(pattern: str, text: str):
    match = re.search(pattern, text, re.MULTILINE)
    if not match:
        return None
    return [float(match.group(1)), float(match.group(2))]

with open(show_path, "r", encoding="utf-8") as f:
    text = f.read()

bounds_match = re.search(
    r"^bounds:\s+\(long:\s*([-0-9.]+),\s*lat:\s*([-0-9.]+)\)\s+\(long:\s*([-0-9.]+),\s*lat:\s*([-0-9.]+)\)",
    text,
    re.MULTILINE,
)

header = {
    "spec_version": int_value(r"^pmtiles spec version:\s+(\d+)", text),
    "tile_type": (re.search(r"^tile type:\s+(.+)$", text, re.MULTILINE) or [None, None])[1],
    "minzoom": int_value(r"^min zoom:\s+(\d+)", text),
    "maxzoom": int_value(r"^max zoom:\s+(\d+)", text),
    "center": float_pair(r"^center:\s+\(long:\s*([-0-9.]+),\s*lat:\s*([-0-9.]+)\)", text),
    "center_zoom": int_value(r"^center zoom:\s+(\d+)", text),
    "addressed_tiles_count": int_value(r"^addressed tiles count:\s+(\d+)", text),
    "tile_entries_count": int_value(r"^tile entries count:\s+(\d+)", text),
    "tile_contents_count": int_value(r"^tile contents count:\s+(\d+)", text),
}

if bounds_match:
    header["bounds"] = [float(bounds_match.group(i)) for i in range(1, 5)]

with open(output_path, "w", encoding="utf-8") as f:
    json.dump({k: v for k, v in header.items() if v is not None}, f, indent=2)
PY
  rm -f "${show_output}"
}

verify_pmtiles_archive() {
  local pmtiles_path="$1"
  local verify_output

  verify_output="$(mktemp "${TMPDIR:-/tmp}/locarta-pmtiles-verify.XXXXXX.txt")"
  if "${PMTILES_BIN}" verify "${pmtiles_path}" >"${verify_output}" 2>&1; then
    cat "${verify_output}"
    rm -f "${verify_output}"
    return 0
  fi

  if grep -Eq 'header MinZoom=[0-9]+ does not match min tile z [0-9]+' "${verify_output}"; then
    cat "${verify_output}" >&2
    log "Warning: PMTiles minzoom header does not match the first tile zoom."
    log "This can happen for small bbox builds where low zooms have no emitted tiles."
    rm -f "${verify_output}"
    return 0
  fi

  cat "${verify_output}" >&2
  rm -f "${verify_output}"
  return 1
}
