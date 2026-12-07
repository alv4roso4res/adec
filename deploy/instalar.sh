#!/usr/bin/env bash
# Roda NO SERVIDOR, como root. Quem chama é o preparar.sh, a partir do notebook.
# Pode rodar de novo quando quiser: só refaz o que for preciso.
#
#   sudo bash instalar.sh sha-abc1234 [--trocar-token]
set -euo pipefail

tag="${1:?informe a tag, ex.: sha-abc1234}"
trocar_token="${2:-}"
origem="$(cd "$(dirname "$0")" && pwd)"
STACK=/opt/stacks/adec
DONO=alv4roso4res

passo() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
erro() { printf '\n\033[31mERRO: %s\033[0m\n' "$*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || erro "rode com sudo"
[[ -s "$origem/deploy.pub" ]] || erro "falta a chave pública (deploy.pub)"
docker compose version >/dev/null || erro "Docker Compose não encontrado"
docker network inspect edge >/dev/null 2>&1 || erro "a rede 'edge' não existe (docker network create edge)"

passo "Pasta da stack em $STACK"
install -d -o root -g docker -m 750 "$STACK"
install -o root -g docker -m 640 "$origem/compose.yaml" "$STACK/compose.yaml"

passo "Token do GitHub (somente leitura)"
if [[ -s "$STACK/api.env" && "$trocar_token" != "--trocar-token" ]]; then
  echo "Já existe. Para trocar: bash deploy/preparar.sh --trocar-token"
else
  echo "Cole o token classic que tem SÓ o escopo read:packages (não aparece na tela):"
  read -rs token
  token="${token//[[:space:]]/}"
  [[ -n "$token" ]] || erro "token vazio"

  cabecalhos="$(mktemp)"
  # O token vai por stdin (-K -) para não aparecer na lista de processos.
  codigo="$(printf 'header = "Authorization: Bearer %s"\n' "$token" |
    curl -sS -K - -D "$cabecalhos" -o /dev/null -w '%{http_code}' \
      "https://api.github.com/users/$DONO/packages/container/adec-api/versions?per_page=1")" || codigo=000
  escopos="$(tr -d '\r' < "$cabecalhos" | sed -n 's/^x-oauth-scopes: *//Ip')"
  rm -f "$cabecalhos"
  [[ "$codigo" == 200 ]] || erro "o GitHub recusou o token (HTTP $codigo). Ele precisa ser classic, com read:packages."
  [[ "$escopos" == "read:packages" ]] ||
    erro "o token tem escopos demais ($escopos). Como o site é público, crie um só com read:packages."

  umask 027
  cat > "$STACK/api.env" <<ENV
GITHUB_TOKEN=$token
GITHUB_OWNER=$DONO
GITHUB_REPO=adec
TEAM_LOGINS=alv4roso4res,GustaReis-Bit,DrawnGZN
ENV
  chown root:docker "$STACK/api.env"
  chmod 640 "$STACK/api.env"
  echo "Token conferido e salvo em $STACK/api.env"
fi

passo "Script e usuário de deploy"
install -o root -g root -m 755 "$origem/adec-deploy.sh" /usr/local/sbin/adec-deploy
id deploy >/dev/null 2>&1 || useradd --create-home --shell /bin/sh deploy
usermod -p '*' deploy   # sem senha: só entra com a chave

# Os arquivos são do root: nem o próprio usuário "deploy" consegue mudar a regra.
install -d -o root -g root -m 755 /home/deploy/.ssh
# shellcheck disable=SC2016  # $SSH_ORIGINAL_COMMAND é expandido pelo sshd, não aqui
printf 'restrict,command="sudo -n /usr/local/sbin/adec-deploy \\"$SSH_ORIGINAL_COMMAND\\"" %s\n' \
  "$(cat "$origem/deploy.pub")" > /home/deploy/.ssh/authorized_keys
chown root:root /home/deploy/.ssh/authorized_keys
chmod 644 /home/deploy/.ssh/authorized_keys

regra="$(mktemp)"
echo 'deploy ALL=(root) NOPASSWD: /usr/local/sbin/adec-deploy' > "$regra"
visudo -cf "$regra" >/dev/null || erro "regra do sudo inválida"
install -o root -g root -m 440 "$regra" /etc/sudoers.d/adec-deploy
rm -f "$regra"

if sshd -T 2>/dev/null | grep -qi '^allowusers' && ! sshd -T | grep -i '^allowusers' | grep -qw deploy; then
  erro "o sshd tem AllowUsers e o usuário 'deploy' não está na lista"
fi

passo "Primeiro deploy: $tag"
/usr/local/sbin/adec-deploy "$tag" || erro "o deploy falhou.
Se a mensagem acima for 'denied' ou 'unauthorized', o pacote está privado no GHCR.
Deixe adec-api e adec-frontend públicos em https://github.com/$DONO?tab=packages
(pacote > Package settings > Change visibility) e rode de novo."

docker compose --project-directory "$STACK" ps
