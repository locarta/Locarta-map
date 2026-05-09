import type { StyleSpecification } from 'maplibre-gl'

const sourceId = 'locarta'

export function mapStyle(pmtilesUrl: string, layers: string[] = []): StyleSpecification {
  const hasLayer = (id: string) => layers.length === 0 || layers.includes(id)
  const styleLayers: StyleSpecification['layers'] = [
    {
      id: 'background',
      type: 'background',
      paint: { 'background-color': '#f7f1e8' },
    },
  ]

  if (hasLayer('water')) {
    styleLayers.push({
      id: 'water',
      type: 'fill',
      source: sourceId,
      'source-layer': 'water',
      paint: { 'fill-color': '#9fcdd8', 'fill-opacity': 0.92 },
    })
  }

  if (hasLayer('landuse')) {
    styleLayers.push({
      id: 'landuse-park',
      type: 'fill',
      source: sourceId,
      'source-layer': 'landuse',
      filter: ['==', ['get', 'class'], 'park'],
      paint: { 'fill-color': '#c7d9ae', 'fill-opacity': 0.75 },
    })
  }

  if (hasLayer('buildings')) {
    styleLayers.push({
      id: 'buildings',
      type: 'fill',
      source: sourceId,
      'source-layer': 'buildings',
      minzoom: 13,
      paint: { 'fill-color': '#d3c2ae', 'fill-opacity': 0.72 },
    })
  }

  if (hasLayer('waterway')) {
    styleLayers.push({
      id: 'waterway',
      type: 'line',
      source: sourceId,
      'source-layer': 'waterway',
      paint: {
        'line-color': '#79b9c8',
        'line-width': ['interpolate', ['linear'], ['zoom'], 4, 0.4, 10, 1.1, 14, 2],
      },
    })
  }

  if (hasLayer('roads')) {
    styleLayers.push(
      roadLayer('roads-motorway', ['motorway'], '#d15c47', 3, [3, 0.6, 10, 1.4, 14, 3.2]),
      roadLayer('roads-trunk', ['trunk'], '#d98652', 5, [5, 0.5, 10, 1.2, 14, 2.8]),
      roadLayer('roads-primary', ['primary'], '#d9a05b', 6, [6, 0.45, 10, 1.1, 14, 2.4]),
      roadLayer('roads-secondary', ['secondary'], '#b89871', 8, [8, 0.4, 10, 0.95, 14, 2]),
      roadLayer('roads-tertiary', ['tertiary'], '#9f9483', 10, [10, 0.35, 14, 1.6]),
      roadLayer('roads-residential', ['residential'], '#8f877b', 11, [11, 0.3, 14, 1.2]),
      roadLayer('railway', ['rail'], '#6f7680', 8, [8, 0.35, 10, 0.8, 14, 1.5], [2, 2]),
    )
  }

  if (hasLayer('coastline')) {
    styleLayers.push({
      id: 'coastline',
      type: 'line',
      source: sourceId,
      'source-layer': 'coastline',
      paint: {
        'line-color': '#5a9bad',
        'line-width': ['interpolate', ['linear'], ['zoom'], 1, 0.6, 14, 1.2],
      },
    })
  }

  return {
    version: 8,
    name: 'Locarta PMTiles Preview',
    glyphs: 'https://demotiles.maplibre.org/font/{fontstack}/{range}.pbf',
    sources: {
      [sourceId]: {
        type: 'vector',
        url: `pmtiles://${pmtilesUrl}`,
      },
    },
    layers: styleLayers,
  }
}

function roadLayer(
  id: string,
  classes: string[],
  color: string,
  minzoom: number,
  widthStops: number[],
  dasharray?: number[],
): StyleSpecification['layers'][number] {
  return {
    id,
    type: 'line' as const,
    source: sourceId,
    'source-layer': 'roads',
    minzoom,
    filter: ['in', ['get', 'class'], ['literal', classes]],
    paint: {
      'line-color': color,
      'line-width': ['interpolate', ['linear'], ['zoom'], ...widthStops],
      'line-opacity': 0.9,
      ...(dasharray ? { 'line-dasharray': dasharray } : {}),
    },
  } as StyleSpecification['layers'][number]
}
