#!/usr/bin/env bash
# Teste de carga do Mantis (somente leitura) e estimativa de usuários simultâneos.
#
#   ./scripts/teste-carga.sh USUARIO            (a senha é pedida)
#   ./scripts/teste-carga.sh USUARIO ID_DO_CASO
#
# - Rode dentro da pasta do projeto, de preferência fora do horário de uso:
#   durante ~2 minutos o Mantis fica no limite de CPU.
# - Acessa o container do Mantis direto pela rede interna do Docker (sem o
#   Caddy/HTTPS), logado com o usuário informado. Não cria nem altera dados.
# - Usa as imagens httpd:2.4-alpine (ab) e curlimages/curl.
set -euo pipefail

USER_NAME="${1:-}"
ISSUE_ID="${2:-}"
if [ -z "$USER_NAME" ]; then
  echo "Uso: $0 USUARIO [ID_DO_CASO]" >&2
  exit 1
fi
read -r -s -p "Senha de $USER_NAME: " USER_PASS; echo

LEVELS="${LEVELS:-10 30 60}"     # requisições simultâneas testadas
DURATION="${DURATION:-15}"       # segundos por rodada (9 rodadas = ~2,5 min)
HEADROOM="${HEADROOM:-0.6}"      # usar no máximo 60% da capacidade medida

CID=$(docker compose ps -q mantis)
if [ -z "$CID" ]; then
  echo "Container do Mantis não está rodando (rode na pasta do projeto)." >&2
  exit 1
fi
PROJECT=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' "$CID")
NET="${PROJECT}_default"
BASE="http://mantis"
CPUS=$(docker inspect -f '{{.HostConfig.NanoCpus}}' "$CID" | awk '{ if ($1 > 0) printf "%.1f", $1/1e9; else print "sem limite" }')
WORKERS=$(docker exec "$CID" sh -c "grep -h MaxRequestWorkers /etc/apache2/conf-enabled/zz-mpm-limits.conf 2>/dev/null | awk '{print \$2}'" || true)

echo "Rede: $NET | CPUs do Mantis: $CPUS | MaxRequestWorkers: ${WORKERS:-150 (padrão)}"
echo "Baixando imagens de teste (se necessário)..."
docker pull -q httpd:2.4-alpine >/dev/null
docker pull -q curlimages/curl >/dev/null

# ---- Login (formulário em 2 etapas do Mantis) ----
COOKIE=$(printf '%s\n' "$USER_PASS" | docker run --rm -i --network "$NET" --entrypoint sh curlimages/curl -c '
  read -r PASS
  J=/tmp/j; B="$0"; U="$1"
  tok() { grep -o "name=\"login_token\" value=\"[^\"]*" | sed "s/.*value=\"//"; }
  T=$(curl -s -c $J -b $J "$B/login_page.php" | tok)
  T=$(curl -s -c $J -b $J --data-urlencode "username=$U" -d "return=index.php" -d "login_token=$T" "$B/login_password_page.php" | tok)
  curl -s -o /dev/null -c $J -b $J --data-urlencode "username=$U" --data-urlencode "password=$PASS" -d "return=index.php" -d "login_token=$T" "$B/login.php"
  awk "\$6==\"MANTIS_STRING_COOKIE\" {print \$7}" $J
' "$BASE" "$USER_NAME")
if [ -z "$COOKIE" ]; then
  echo "Falha no login: confira usuário e senha." >&2
  exit 1
fi
CURL=(docker run --rm --network "$NET" curlimages/curl -s -b "MANTIS_STRING_COOKIE=$COOKIE")
if ! "${CURL[@]}" "$BASE/my_view_page.php" | grep -q "user-info\">$USER_NAME"; then
  echo "Login não confirmado na página inicial." >&2
  exit 1
fi
if [ -z "$ISSUE_ID" ]; then
  ISSUE_ID=$("${CURL[@]}" "$BASE/view_all_bug_page.php" | grep -o 'view\.php?id=[0-9]*' | head -1 | cut -d= -f2)
fi
echo "Login ok como $USER_NAME. Caso usado no teste: #${ISSUE_ID:-nenhum}"

PAGES=("my_view_page.php" "view_all_bug_page.php")
WEIGHTS=(30 30)
if [ -n "$ISSUE_ID" ]; then PAGES+=("view.php?id=$ISSUE_ID"); WEIGHTS+=(40); fi

ab_run() { # concorrência, página, segundos
  docker run --rm --network "$NET" --entrypoint ab httpd:2.4-alpine \
    -q -k -t "$3" -n 10000000 -c "$1" -C "MANTIS_STRING_COOKIE=$COOKIE" "$BASE/$2" 2>&1
}

# Aquecimento (opcache, cache do banco)
for p in "${PAGES[@]}"; do ab_run 2 "$p" 3 >/dev/null; done

RESULTS=$(mktemp)
printf '\n%-26s %5s %9s %9s %9s %7s\n' "Página" "Simult" "Req/s" "Média ms" "p95 ms" "Erros"
for c in $LEVELS; do
  for p in "${PAGES[@]}"; do
    STATS_FILE=$(mktemp)
    ( sleep $(( DURATION / 2 )); docker stats --no-stream --format '{{.CPUPerc}} {{.MemUsage}}' "$CID" > "$STATS_FILE" ) &
    OUT=$(ab_run "$c" "$p" "$DURATION")
    wait
    RPS=$(awk '/Requests per second/ {print $4}' <<<"$OUT")
    MEAN=$(awk '/Time per request:.*\(mean\)$/ {print $4}' <<<"$OUT")
    P95=$(awk '$1=="95%" {print $2}' <<<"$OUT")
    FAIL=$(awk '/Failed requests/ {f=$3} /Non-2xx/ {n=$3} END {print f+n}' <<<"$OUT")
    printf '%-26s %5s %9s %9s %9s %7s   [CPU/RAM: %s]\n' "${p%%\?*}" "$c" "$RPS" "$MEAN" "${P95:-?}" "$FAIL" "$(cat "$STATS_FILE")"
    echo "$c $p $RPS $FAIL" >> "$RESULTS"
    rm -f "$STATS_FILE"
  done
done

# ---- Estimativa ----
# Vazão da mistura de páginas = média harmônica ponderada da MELHOR vazão de cada página
WEIGHTS_STR="${WEIGHTS[*]}"
PAGES_STR="${PAGES[*]}"
awk -v pages="$PAGES_STR" -v weights="$WEIGHTS_STR" -v head="$HEADROOM" '
  BEGIN { np = split(pages, P, " "); split(weights, W, " ") }
  { if ($3 > best[$2]) best[$2] = $3; if ($4 > 0) errs += $4 }
  END {
    for (i = 1; i <= np; i++) { tw += W[i]; t += W[i] / best[P[i]] }
    mix = tw / t; safe = mix * head
    printf "\nVazão máxima (mistura de páginas): %.1f páginas/s\n", mix
    printf "Operando com folga (%.0f%%):          %.1f páginas/s\n", head * 100, safe
    printf "\nUsuários ATIVOS ao mesmo tempo (estimativa):\n"
    printf "  - pico  (1 página a cada 15 s): ~%d\n", safe * 15
    printf "  - normal (1 página a cada 30 s): ~%d\n", safe * 30
    if (errs > 0) printf "\nATENÇÃO: %d requisições com erro. Veja: docker compose logs mantis\n", errs
  }' "$RESULTS"
rm -f "$RESULTS"
