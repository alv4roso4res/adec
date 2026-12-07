#!/usr/bin/env bash
# Coloca uma versão do ADEC no ar. Instalado em /usr/local/sbin/adec-deploy.
#
#   sudo adec-deploy sha-abc1234
#
# O GitHub Actions chega aqui por SSH com o usuário "deploy", que não tem shell:
# a chave dele só executa este script, e o script só aceita uma tag sha-<7 hex>.
# Voltar versão é rodar de novo com a tag antiga.
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

STACK=/opt/stacks/adec
REPO=https://github.com/alv4roso4res/adec

tag="${1:-}"
if [[ ! "$tag" =~ ^sha-[0-9a-f]{7}$ ]]; then
  echo "Uso: adec-deploy sha-<7 caracteres do commit>" >&2
  exit 2
fi

# Um deploy por vez.
exec 9>/run/lock/adec-deploy.lock
flock -w 180 9 || { echo "Outro deploy está em andamento." >&2; exit 1; }

cd "$STACK"
export IMAGE_TAG="$tag"   # vale mais que o .env para o docker compose

# Baixa as duas imagens antes de mexer no que está no ar: se faltar alguma,
# o site continua na versão atual.
echo "Baixando $tag do GHCR"
for tentativa in 1 2 3; do
  docker compose --progress plain pull --quiet && break
  if [[ $tentativa == 3 ]]; then
    echo "Não consegui baixar as imagens. O site segue na versão anterior." >&2
    exit 1
  fi
  sleep 5
done

echo "Trocando os containers"
if ! docker compose --progress plain up -d --wait --wait-timeout 120 --remove-orphans; then
  echo "A versão $tag não ficou saudável. Últimos logs:" >&2
  docker compose logs --tail 40 >&2
  exit 1
fi

# Guarda a tag para o Dockge e para comandos manuais.
printf 'IMAGE_TAG=%s\n' "$tag" > .env

# Apaga imagens deste projeto com mais de 7 dias que não estão em uso.
docker image prune -af --filter "label=org.opencontainers.image.source=$REPO" \
  --filter until=168h >/dev/null || true

echo "No ar: $tag"
