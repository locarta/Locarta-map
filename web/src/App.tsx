import { useEffect, useRef, useState } from 'react'
import maplibregl from 'maplibre-gl'
import { AlertCircle, CheckCircle2, Loader2 } from 'lucide-react'
import { mapStyle } from './mapStyle'
import { ensurePmtilesProtocol } from './pmtilesProtocol'

type TileInfo = {
  ok: boolean
  filename: string | null
  path: string | null
  sizeBytes: number | null
  bounds: [number, number, number, number] | null
  center: [number, number, number] | null
  layers: string[]
  error: string | null
}

const tileUrl = `${window.location.origin}/tiles/current.pmtiles`

declare global {
  interface Window {
    __LOCARTA_MAP__?: maplibregl.Map
  }
}

export function App() {
  const mapEl = useRef<HTMLDivElement | null>(null)
  const mapRef = useRef<maplibregl.Map | null>(null)
  const [tileInfo, setTileInfo] = useState<TileInfo | null>(null)
  const [status, setStatus] = useState<'loading' | 'ready' | 'error'>('loading')
  const [message, setMessage] = useState('Loading PMTiles')

  useEffect(() => {
    let cancelled = false

    async function loadInfo() {
      try {
        const response = await fetch('/api/tile-info', { cache: 'no-store' })
        const info = (await response.json()) as TileInfo
        if (cancelled) return
        setTileInfo(info)
        if (!info.ok) {
          setStatus('error')
          setMessage(info.error ?? 'No PMTiles file found.')
        }
      } catch {
        if (!cancelled) {
          setStatus('error')
          setMessage('Could not read tile server status.')
        }
      }
    }

    loadInfo()
    return () => {
      cancelled = true
    }
  }, [])

  useEffect(() => {
    if (!mapEl.current || tileInfo?.ok !== true || mapRef.current) return

    ensurePmtilesProtocol()

    const initialCenter: [number, number] = tileInfo.center
      ? [tileInfo.center[0], tileInfo.center[1]]
      : [-97.7431, 30.2672]

    const map = new maplibregl.Map({
      container: mapEl.current,
      style: mapStyle(tileUrl, tileInfo.layers),
      center: initialCenter,
      zoom: tileInfo.center?.[2] ?? 10,
      hash: true,
    })

    mapRef.current = map
    if (import.meta.env.DEV) {
      window.__LOCARTA_MAP__ = map
    }
    map.addControl(new maplibregl.NavigationControl({ visualizePitch: true }), 'top-right')

    map.on('load', () => {
      setStatus('ready')
      setMessage('Map loaded')
      if (tileInfo.bounds && !boundsContainPoint(tileInfo.bounds, map.getCenter().toArray())) {
        fitToTiles(map, tileInfo.bounds)
        setMessage('Map loaded, fitted to tile bounds')
      }
    })

    map.on('error', (event) => {
      const error = event.error
      setStatus('error')
      setMessage(error?.message || 'Map failed to load.')
    })

    return () => {
      if (window.__LOCARTA_MAP__ === map) {
        delete window.__LOCARTA_MAP__
      }
      map.remove()
      mapRef.current = null
    }
  }, [tileInfo])

  return (
    <main>
      <header className="topbar">
        <div>
          <h1>Locarta PMTiles Preview</h1>
          <p>{tileInfo?.filename ?? 'No PMTiles selected'}</p>
        </div>
        <div className={`status status-${status}`}>
          {status === 'loading' ? <Loader2 className="spin" size={18} /> : null}
          {status === 'ready' ? <CheckCircle2 size={18} /> : null}
          {status === 'error' ? <AlertCircle size={18} /> : null}
          <span>{message}</span>
        </div>
      </header>

      <section className="map-wrap">
        <div ref={mapEl} className="map" />
        {tileInfo?.ok && tileInfo.bounds ? (
          <button
            className="fit-button"
            type="button"
            onClick={() => {
              if (tileInfo.bounds) fitCurrentMap(mapRef.current, tileInfo.bounds)
            }}
          >
            Fit to tiles
          </button>
        ) : null}
        {tileInfo?.ok === false ? (
          <div className="empty-state">
            <h2>No PMTiles file found</h2>
            <p>{tileInfo.error}</p>
            <code>npm run build:tiles</code>
          </div>
        ) : null}
      </section>

      <footer>
        <span>{formatBytes(tileInfo?.sizeBytes)}</span>
        <span className="bounds-text">{boundsLabel(tileInfo)}</span>
        <a href="https://locarta.art/" target="_blank" rel="noreferrer">
          locarta.art
        </a>
      </footer>
    </main>
  )
}

function fitCurrentMap(map: maplibregl.Map | null, bounds: [number, number, number, number]): void {
  if (!map) return
  fitToTiles(map, bounds)
}

function fitToTiles(map: maplibregl.Map, bounds: [number, number, number, number]): void {
  map.fitBounds(
    [
      [bounds[0], bounds[1]],
      [bounds[2], bounds[3]],
    ],
    { padding: 48, maxZoom: 11, duration: 600 },
  )
}

function boundsContainPoint(bounds: [number, number, number, number], point: [number, number]): boolean {
  const [west, south, east, north] = bounds
  const [lon, lat] = point
  return lon >= west && lon <= east && lat >= south && lat <= north
}

function boundsLabel(info: TileInfo | null): string {
  if (!info?.ok) return 'Run with PMTILES_PATH=/path/to/file.pmtiles npm run dev'
  if (!info.bounds) return info.path ?? 'No bounds available'
  const [west, south, east, north] = info.bounds
  return `Bounds ${west.toFixed(4)}, ${south.toFixed(4)}, ${east.toFixed(4)}, ${north.toFixed(4)}`
}

function formatBytes(value: number | null | undefined): string {
  if (!value) return 'No file size'
  const units = ['B', 'KB', 'MB', 'GB']
  let size = value
  let unit = 0
  while (size >= 1024 && unit < units.length - 1) {
    size /= 1024
    unit += 1
  }
  return `${size.toFixed(unit === 0 ? 0 : 1)} ${units[unit]}`
}
