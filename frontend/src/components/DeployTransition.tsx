import { useEffect, useState, type CSSProperties } from 'react'
import type { VersionChange } from '../hooks/useVersionReload'
import { getCommits } from '../services/api'
import { prettyCommit } from '../utils/format'
import './DeployTransition.css'

// A troca de versão acontece em duas páginas: a antiga cobre a tela e vira o SHA;
// depois do reload, a nova começa no mesmo quadro e se abre a partir do centro.
// O sessionStorage leva os dados de uma para a outra.
const STORAGE_KEY = 'adec:deploy'
const MAX_AGE_MS = 20_000

const FLIP_MS = 70
const FLIP_START_MS = 900 // espera a tela ser coberta
const RELOAD_MS = 4600
const OPEN_MS = 2400

const HEX = '0123456789abcdef'

interface Summary {
  message: string
  author: string
}

interface Arrival {
  to: string
  summary: Summary | null
}

const reducedMotion = () => window.matchMedia('(prefers-reduced-motion: reduce)').matches

// Só vale se acabou de acontecer e se esta página é mesmo a versão nova.
function readArrival(): Arrival | null {
  try {
    const saved = JSON.parse(sessionStorage.getItem(STORAGE_KEY) ?? 'null') as
      | (Arrival & { at: number })
      | null
    if (!saved || Date.now() - saved.at > MAX_AGE_MS) return null
    return saved.to === import.meta.env.VITE_APP_VERSION ? saved : null
  } catch {
    return null
  }
}

function saveArrival(arrival: Arrival) {
  try {
    sessionStorage.setItem(STORAGE_KEY, JSON.stringify({ ...arrival, at: Date.now() }))
  } catch {
    // sem sessionStorage, a página nova só abre sem a segunda metade da animação
  }
}

/** Letras do painel no passo `step`: cada posição gira e para, da esquerda para a direita. */
function flapText(from: string, to: string, step: number): string[] {
  return [...to].map((char, i) => {
    const begin = i * 3
    if (step >= begin + 8) return char
    if (step <= begin) return from[i] ?? ' '
    return HEX[(i * 7 + step * 5) % HEX.length]
  })
}

function Board({ chars, summary }: { chars: string[]; summary: Summary | null }) {
  return (
    <div className="deploy-board">
      <p className="deploy-title" role="status">Nova versão no ar</p>
      <div className="deploy-flaps" aria-label={chars.join('')}>
        {chars.map((char, i) => (
          <span key={i} className="deploy-flap" aria-hidden="true">
            <span key={char} className="deploy-char">
              {char}
            </span>
          </span>
        ))}
      </div>
      {/* Ocupa o lugar mesmo vazio, para o painel não pular. */}
      <p className={`deploy-summary ${summary ? 'is-on' : ''}`}>
        {summary && (
          <>
            {summary.message}
            <span className="deploy-author">por {summary.author}</span>
          </>
        )}
      </p>
    </div>
  )
}

/** Página antiga: cobre a tela a partir da pílula de versão e recarrega no fim. */
function Departure({ change }: { change: VersionChange }) {
  const { from, to } = change
  const [step, setStep] = useState(() => (reducedMotion() ? Infinity : 0))
  const [summary, setSummary] = useState<Summary | null>(null)
  const [origin] = useState<CSSProperties>(() => {
    const pill = document.querySelector('.topbar .version')?.getBoundingClientRect()
    if (!pill) return {}
    return {
      '--x': `${pill.left + pill.width / 2}px`,
      '--y': `${pill.top + pill.height / 2}px`,
    } as CSSProperties
  })

  useEffect(() => {
    const controller = new AbortController()
    let found: Summary | null = null

    getCommits({ signal: controller.signal })
      .then((commits) => {
        const commit = commits.find((c) => c.sha.startsWith(to))
        if (!commit) return
        found = {
          message: prettyCommit(commit.message),
          author: commit.author.login ?? commit.author.name,
        }
        setSummary(found)
      })
      .catch(() => {
        // o resumo é opcional: sem ele, o painel mostra só a versão
      })

    let flips: ReturnType<typeof setInterval> | undefined
    const start = setTimeout(() => {
      flips = setInterval(() => setStep((s) => s + 1), FLIP_MS)
    }, FLIP_START_MS)
    const reload = setTimeout(() => {
      saveArrival({ to, summary: found })
      window.location.reload()
    }, RELOAD_MS)

    return () => {
      controller.abort()
      clearTimeout(start)
      clearInterval(flips)
      clearTimeout(reload)
    }
  }, [to])

  return (
    <div className="deploy is-closing" style={origin}>
      <Board chars={flapText(from, to, step)} summary={summary} />
    </div>
  )
}

/** Página nova: começa coberta, igual ao último quadro da antiga, e se abre. */
function Opening({ arrival, onDone }: { arrival: Arrival; onDone: () => void }) {
  useEffect(() => {
    const timer = setTimeout(onDone, OPEN_MS)
    return () => clearTimeout(timer)
  }, [onDone])

  return (
    <div className="deploy is-opening">
      <div className="deploy-cover">
        <Board chars={[...arrival.to]} summary={arrival.summary} />
      </div>
      <div className="deploy-ring" />
    </div>
  )
}

function DeployTransition({ change }: { change: VersionChange | null }) {
  const [arrival, setArrival] = useState(readArrival)
  const [finish] = useState(() => () => setArrival(null))

  useEffect(() => {
    try {
      sessionStorage.removeItem(STORAGE_KEY)
    } catch {
      // nada a limpar
    }
  }, [])

  if (change) return <Departure change={change} />
  if (arrival) return <Opening arrival={arrival} onDone={finish} />
  return null
}

export default DeployTransition
