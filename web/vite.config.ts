import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import react from '@vitejs/plugin-react'
import { PMTiles, type RangeResponse, type Source } from 'pmtiles'
import { defineConfig, type Plugin } from 'vite'

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(__dirname, '..')
const outputDir = path.resolve(repoRoot, 'pipeline/output')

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

class NodeFileSource implements Source {
  constructor(private readonly filePath: string) {}

  getKey(): string {
    return this.filePath
  }

  async getBytes(offset: number, length: number): Promise<RangeResponse> {
    const handle = await fs.promises.open(this.filePath, 'r')
    try {
      const buffer = Buffer.alloc(length)
      const { bytesRead } = await handle.read(buffer, 0, length, offset)
      const bytes = buffer.subarray(0, bytesRead)
      return { data: bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) }
    } finally {
      await handle.close()
    }
  }
}

function resolvePmtilesPath(): string | null {
  if (process.env.PMTILES_PATH?.trim()) {
    return path.resolve(repoRoot, process.env.PMTILES_PATH.trim())
  }

  if (!fs.existsSync(outputDir)) {
    return null
  }

  const files = fs
    .readdirSync(outputDir)
    .filter((name) => name.endsWith('.pmtiles'))
    .map((name) => {
      const fullPath = path.join(outputDir, name)
      return { name, fullPath, mtimeMs: fs.statSync(fullPath).mtimeMs }
    })
    .sort((a, b) => b.mtimeMs - a.mtimeMs)

  return files[0]?.fullPath ?? null
}

async function tileInfo(pmtilesPath: string | null): Promise<TileInfo> {
  if (!pmtilesPath) {
    return {
      ok: false,
      filename: null,
      path: null,
      sizeBytes: null,
      bounds: null,
      center: null,
      layers: [],
      error: `No .pmtiles file found in ${path.relative(repoRoot, outputDir)}. Run npm run build:tiles or set PMTILES_PATH.`,
    }
  }

  try {
    const stat = fs.statSync(pmtilesPath)
    if (!stat.isFile()) {
      throw new Error('path is not a file')
    }
    const pmtiles = new PMTiles(new NodeFileSource(pmtilesPath))
    const header = await pmtiles.getHeader()
    const metadata = (await pmtiles.getMetadata()) as { vector_layers?: { id?: string }[] }
    return {
      ok: true,
      filename: path.basename(pmtilesPath),
      path: pmtilesPath,
      sizeBytes: stat.size,
      bounds: [header.minLon, header.minLat, header.maxLon, header.maxLat],
      center: [header.centerLon, header.centerLat, header.centerZoom],
      layers: metadata.vector_layers?.flatMap((layer) => (layer.id ? [layer.id] : [])) ?? [],
      error: null,
    }
  } catch (error) {
    return {
      ok: false,
      filename: path.basename(pmtilesPath),
      path: pmtilesPath,
      sizeBytes: null,
      bounds: null,
      center: null,
      layers: [],
      error: error instanceof Error ? error.message : 'Unable to read PMTiles file.',
    }
  }
}

function pmtilesServer(): Plugin {
  return {
    name: 'locarta-pmtiles-server',
    configureServer(server) {
      server.middlewares.use('/api/tile-info', async (_req, res) => {
        const info = await tileInfo(resolvePmtilesPath())
        res.setHeader('Content-Type', 'application/json')
        res.end(JSON.stringify(info))
      })

      server.middlewares.use('/tiles/current.pmtiles', async (req, res) => {
        const info = await tileInfo(resolvePmtilesPath())
        if (!info.ok || !info.path || info.sizeBytes === null) {
          res.statusCode = 404
          res.end(info.error ?? 'PMTiles file not found.')
          return
        }

        const range = req.headers.range
        res.setHeader('Accept-Ranges', 'bytes')
        res.setHeader('Content-Type', 'application/octet-stream')
        res.setHeader('Access-Control-Allow-Origin', '*')

        if (range) {
          const match = /^bytes=(\d*)-(\d*)$/.exec(range)
          if (!match) {
            res.statusCode = 416
            res.end()
            return
          }

          const start = match[1] ? Number(match[1]) : 0
          const end = match[2] ? Number(match[2]) : info.sizeBytes - 1
          if (start >= info.sizeBytes || end >= info.sizeBytes || start > end) {
            res.statusCode = 416
            res.setHeader('Content-Range', `bytes */${info.sizeBytes}`)
            res.end()
            return
          }

          res.statusCode = 206
          res.setHeader('Content-Range', `bytes ${start}-${end}/${info.sizeBytes}`)
          res.setHeader('Content-Length', String(end - start + 1))
          fs.createReadStream(info.path, { start, end }).pipe(res)
          return
        }

        res.setHeader('Content-Length', String(info.sizeBytes))
        fs.createReadStream(info.path).pipe(res)
      })
    },
  }
}

export default defineConfig({
  plugins: [react(), pmtilesServer()],
})
