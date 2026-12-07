#!/usr/bin/env bash
# Roda NO NOTEBOOK, uma vez. Prepara o servidor para receber deploys do GitHub
# Actions e mostra os valores para cadastrar no GitHub e no Tailscale.
#
#   bash deploy/preparar.sh                  # usa "ssh codecrew"
#   bash deploy/preparar.sh --trocar-token   # troca o token do GitHub no servidor
#   SERVIDOR=outro-host bash deploy/preparar.sh
set -euo pipefail

cd "$(dirname "$0")"
SERVIDOR="${SERVIDOR:-codecrew}"
REPO=alv4roso4res/adec
CHAVE="$HOME/.ssh/adec_deploy"
opcao="${1:-}"
if [[ -n "$opcao" && "$opcao" != "--trocar-token" ]]; then
  echo "Uso: bash deploy/preparar.sh [--trocar-token]" >&2
  exit 2
fi

echo "==> Testando o acesso a $SERVIDOR"
ip="$(ssh "$SERVIDOR" tailscale ip -4 | head -n1)"
chave_host="$(ssh "$SERVIDOR" cat /etc/ssh/ssh_host_ed25519_key.pub | cut -d' ' -f1,2)"
[[ -n "$ip" && "$chave_host" == ssh-ed25519\ * ]] || { echo "Não consegui ler os dados do servidor." >&2; exit 1; }

tag="sha-$(git ls-remote "https://github.com/$REPO" refs/heads/main | cut -c1-7)"
[[ "$tag" =~ ^sha-[0-9a-f]{7}$ ]] || { echo "Não consegui descobrir o último commit da main." >&2; exit 1; }
echo "    servidor: $ip | versão da main: $tag"

if [[ ! -f "$CHAVE" ]]; then
  echo "==> Criando a chave que o GitHub vai usar"
  ssh-keygen -q -t ed25519 -N '' -C 'github-actions-adec' -f "$CHAVE"
fi

echo "==> Enviando os arquivos e instalando (o servidor vai pedir a sua senha do sudo)"
destino="$(ssh "$SERVIDOR" mktemp -d)"
scp -q compose.yaml adec-deploy.sh instalar.sh "$SERVIDOR:$destino/"
scp -q "$CHAVE.pub" "$SERVIDOR:$destino/deploy.pub"
# shellcheck disable=SC2029  # as variáveis são mesmo do notebook
ssh -t "$SERVIDOR" "sudo bash $destino/instalar.sh $tag $opcao; r=\$?; rm -rf $destino; exit \$r"

echo
echo "==> Testando a chave de deploy"
conhecidos="$(mktemp)"
trap 'rm -f "$conhecidos"' EXIT
echo "$ip $chave_host" > "$conhecidos"
ssh -i "$CHAVE" -o IdentitiesOnly=yes -o BatchMode=yes -o UserKnownHostsFile="$conhecidos" \
  "deploy@$ip" "$tag"

# Repositórios criados depois de 15/07/2026 têm os IDs numéricos no "subject".
subject="$(curl -fsS "https://api.github.com/repos/$REPO" | python3 -c '
import json, sys
r = json.load(sys.stdin)
o = r["owner"]
print("repo:%s@%s/%s@%s:environment:producao" % (o["login"], o["id"], r["name"], r["id"]))')" ||
  subject="(não consegui consultar a API do GitHub; rode de novo em alguns minutos)"

cat <<FIM

=====================================================================
SERVIDOR PRONTO. Guarde estes valores para os próximos passos.

TAILSCALE  Trust credentials > OpenID Connect > GitHub
  Subject: $subject

GITHUB  Settings > Environments > producao > Environment secrets
  DEPLOY_HOST
    $ip
  DEPLOY_KNOWN_HOSTS
    $ip $chave_host
  DEPLOY_SSH_KEY
    (o conteúdo inteiro do arquivo; mostre com:  cat $CHAVE )
=====================================================================
FIM
