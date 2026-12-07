#!/bin/sh
# Cria um arquivo de swap na VPS (rode como root). Pode rodar de novo sem problema.
#   ./scripts/criar-swap.sh        -> 2G
#   ./scripts/criar-swap.sh 4G
# Evita que o Linux mate processos (ex.: o banco) num pico de memória.
set -eu

SIZE="${1:-2G}"
SWAPFILE=/swapfile

if [ "$(id -u)" -ne 0 ]; then
  echo "Rode como root (sudo $0)." >&2
  exit 1
fi

if swapon --show=NAME --noheadings | grep -qx "$SWAPFILE"; then
  echo "Swap $SWAPFILE já está ativo:"
else
  if [ ! -f "$SWAPFILE" ]; then
    fallocate -l "$SIZE" "$SWAPFILE" 2>/dev/null \
      || dd if=/dev/zero of="$SWAPFILE" bs=1M count="$(numfmt --from=iec "$SIZE" | awk '{print int($1/1048576)}')" status=none
    chmod 600 "$SWAPFILE"
    mkswap "$SWAPFILE" >/dev/null
  fi
  swapon "$SWAPFILE"
  echo "Swap ativado:"
fi

# Mantém o swap após reiniciar
grep -q "^$SWAPFILE " /etc/fstab || echo "$SWAPFILE none swap sw 0 0" >> /etc/fstab

# Usa o swap só como reserva (o padrão, 60, troca para o disco cedo demais)
echo 'vm.swappiness=10' > /etc/sysctl.d/99-swappiness.conf
sysctl -q -p /etc/sysctl.d/99-swappiness.conf

swapon --show
free -h
