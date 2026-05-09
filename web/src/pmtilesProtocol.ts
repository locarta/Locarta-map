import maplibregl from 'maplibre-gl'
import { Protocol } from 'pmtiles'

let protocol: Protocol | null = null
let registered = false

export function ensurePmtilesProtocol(): void {
  if (!protocol) {
    protocol = new Protocol()
  }

  if (!registered) {
    maplibregl.addProtocol('pmtiles', protocol.tile)
    registered = true
  }
}
