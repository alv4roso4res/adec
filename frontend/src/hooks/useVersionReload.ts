import { useState } from 'react'
import { usePolling } from './usePolling'

interface VersionFile {
  version: string
}

export interface VersionChange {
  from: string
  to: string
}

// Função de módulo (estável), como o usePolling exige.
async function fetchVersionFile({ signal }: { signal: AbortSignal }): Promise<VersionFile> {
  const res = await fetch('/version.json', { cache: 'no-store', signal })
  if (!res.ok) throw new Error(`version.json: ${res.status}`)
  return (await res.json()) as VersionFile
}

/**
 * Consulta /version.json a cada 5 s. Se a versão mudar em relação à que a
 * página carregou, devolve a troca em `change` (quem recarrega a página é o
 * DeployTransition, no fim da animação). `offline` fica true enquanto a consulta
 * falha (ex.: container sendo recriado) depois de já ter funcionado uma vez.
 */
export function useVersionReload(): { offline: boolean; change: VersionChange | null } {
  const { data, error } = usePolling(fetchVersionFile, 5000)
  const [initial, setInitial] = useState<string | null>(null)
  const [change, setChange] = useState<VersionChange | null>(null)

  // Ajuste de estado durante o render (padrão do React para "valor anterior").
  if (data && initial === null) setInitial(data.version)
  if (data && initial !== null && change === null && data.version !== initial) {
    setChange({ from: initial, to: data.version })
  }

  return { offline: error !== null && data !== undefined, change }
}
