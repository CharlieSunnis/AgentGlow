import http from 'http'
import { URL } from 'url'
import { AgentStateEngine, normalizeState } from './stateEngine'

export class LocalHookServer {
  private server: http.Server | null = null
  public readonly port: number

  constructor(
    private engine: AgentStateEngine,
    port = 4789
  ) {
    this.port = port
  }

  public start(): Promise<void> {
    return new Promise((resolve, reject) => {
      if (this.server) {
        resolve()
        return
      }

      this.server = http.createServer((req, res) => {
        res.setHeader('Content-Type', 'application/json; charset=utf-8')
        res.setHeader('Access-Control-Allow-Origin', '*')

        const reqUrl = new URL(req.url || '/', `http://127.0.0.1:${this.port}`)
        const pathname = reqUrl.pathname

        if (req.method === 'GET' && pathname === '/status') {
          res.writeHead(200)
          res.end(
            JSON.stringify({
              ok: true,
              effectiveState: this.engine.getEffectiveState(),
              sessions: this.engine.getSessions()
            })
          )
          return
        }

        if (req.method === 'GET' && pathname.startsWith('/state/')) {
          const raw = pathname.slice('/state/'.length).replace(/\/+$/, '')
          const state = normalizeState(raw)
          if (!state) {
            res.writeHead(400)
            res.end(JSON.stringify({ ok: false, error: `Invalid state: ${raw}` }))
            return
          }
          const agent = reqUrl.searchParams.get('agent') || 'http'
          const session = reqUrl.searchParams.get('session') || 'default'
          const detail = reqUrl.searchParams.get('detail') || undefined
          this.engine.report(agent, state, session, detail)
          res.writeHead(200)
          res.end(
            JSON.stringify({
              ok: true,
              effectiveState: this.engine.getEffectiveState()
            })
          )
          return
        }

        if (req.method === 'POST' && pathname === '/hook') {
          let body = ''
          req.on('data', (chunk) => {
            body += chunk.toString()
            if (body.length > 64_000) {
              req.destroy()
            }
          })
          req.on('end', () => {
            try {
              const payload = JSON.parse(body || '{}') as {
                agent?: string
                state?: string
                session?: string
                detail?: string
              }
              const state = normalizeState(payload.state || '')
              if (!state) {
                res.writeHead(400)
                res.end(JSON.stringify({ ok: false, error: 'Missing or invalid state' }))
                return
              }
              this.engine.report(
                payload.agent || 'agent',
                state,
                payload.session || 'default',
                payload.detail
              )
              res.writeHead(200)
              res.end(
                JSON.stringify({
                  ok: true,
                  effectiveState: this.engine.getEffectiveState()
                })
              )
            } catch {
              res.writeHead(400)
              res.end(JSON.stringify({ ok: false, error: 'Invalid JSON payload' }))
            }
          })
          return
        }

        if (pathname === '/reset') {
          this.engine.clearAll()
          res.writeHead(200)
          res.end(JSON.stringify({ ok: true, effectiveState: 'idle' }))
          return
        }

        res.writeHead(404)
        res.end(JSON.stringify({ ok: false, error: 'Not found' }))
      })

      this.server.on('error', (err) => {
        console.error('[LocalHookServer] Error:', err)
        reject(err)
      })

      this.server.listen(this.port, '127.0.0.1', () => {
        resolve()
      })
    })
  }

  public stop(): void {
    if (this.server) {
      this.server.close()
      this.server = null
    }
  }
}
