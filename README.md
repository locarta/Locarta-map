# Locarta PMTiles

Small toolkit for building a Locarta-style PMTiles archive and checking it in a local browser preview. It is the public, standalone tile helper behind experiments for [locarta.art](https://locarta.art/).

<video src="docs/assets/locarta-pmtiles-demo.mp4" controls width="720"></video>

[Watch the demo video](docs/assets/locarta-pmtiles-demo.mp4)

## What You Get

- One command to build a small Austin PMTiles archive.
- A local browser preview powered by MapLibre and PMTiles.
- A `PMTILES_PATH=... npm run dev` flow for previewing any existing PMTiles file.
- No deploy scripts, cloud accounts, credentials, or private Locarta app code.

## Requirements

- Node.js 20+
- `npm`
- `curl` or `wget`
- `python3`
- `osmium`
- Docker or Java 21+

The build script uses [Planetiler](https://github.com/onthegomap/planetiler). If Docker is available it will use Docker automatically; otherwise it downloads and runs the Planetiler jar with Java.

Supported environments:

- Linux: supported directly.
- macOS: supported directly when the required tools are installed, for example with Homebrew.
- Windows: use WSL2 for tile builds. The web preview can run on native Windows, but the tile pipeline expects a Unix-like shell and command-line GIS tools.

Install hints:

```bash
# Ubuntu / Debian / WSL2
sudo apt-get update
sudo apt-get install -y curl python3 osmium-tool

# macOS with Homebrew
brew install node python osmium-tool
```

Docker is the easiest Planetiler runtime. If you do not use Docker, install Java 21+.

## Quick Start

```bash
npm install
npm run doctor
npm run build:tiles
npm run dev
```

Open the URL printed by Vite, usually:

```text
http://localhost:5173
```

The default build uses the Texas Geofabrik extract clipped to Austin and writes:

```text
pipeline/output/locarta-us-texas-austin.pmtiles
```

## Build Another Region

Geofabrik region names are URL paths from `https://download.geofabrik.de/`.

```bash
OSM_EXTRACT=europe/belgium OUTPUT_NAME=belgium.pmtiles npm run build:tiles
```

For a small test area, pass a bounding box in `W,S,E,N` order:

```bash
BBOX="-122.55,37.68,-122.32,37.88" OSM_EXTRACT=north-america/us/california OUTPUT_NAME=san-francisco.pmtiles npm run build:tiles
```

## Preview A Specific File

By default, the preview app loads the newest `.pmtiles` file in `pipeline/output`.

To point at a specific file:

```bash
PMTILES_PATH=./pipeline/output/belgium.pmtiles npm run dev
```

Absolute paths also work:

```bash
PMTILES_PATH=/data/maps/custom.pmtiles npm run dev
```

## Commands

```bash
npm run build:tiles  # build pipeline/output/<OUTPUT_NAME>
npm run doctor       # check local build tools
npm run validate     # verify the configured or provided PMTiles file
npm run dev          # open the local preview UI
npm run build        # build the preview UI
npm run typecheck    # type-check the preview UI
```

## Configuration

Defaults live in `pipeline/config.env`. You can edit that file or override values from the shell.

Useful values:

```bash
OSM_EXTRACT=north-america/us/texas
OUTPUT_NAME=locarta-us-texas-austin.pmtiles
MIN_ZOOM=0
MAX_ZOOM=15
BBOX=-97.95,30.10,-97.55,30.52
PLANETILER_RUNTIME=auto
```

Large generated files are ignored by git. The important output folder is:

```text
pipeline/output/
```

## Notes

The PMTiles schema is intentionally small: water, waterways, landuse parks, roads, buildings, and coastline. It is meant for Locarta-style map previews and exports, not as a general-purpose OpenStreetMap basemap.

## License

MIT
