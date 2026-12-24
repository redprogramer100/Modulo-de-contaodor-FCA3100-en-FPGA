#!/usr/bin/env bash
# Regenera el bloque "# ARCHIVOS RTL" de contador_ibmetro.qsf a partir de ../rtl/*.v
# (excepto los bancos de prueba tb_*.v). Uso: bash quartus/actualizar_archivos.sh
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
QSF="$DIR/contador_ibmetro.qsf"
RTL="$DIR/../rtl"
INI='# --- ARCHIVOS RTL (inicio)'
FIN='# --- ARCHIVOS RTL (fin)'

grep -q "^$INI" "$QSF" || { echo "No se encontró el marcador de inicio en $QSF" >&2; exit 1; }
grep -q "^$FIN" "$QSF" || { echo "No se encontró el marcador de fin en $QSF" >&2; exit 1; }

BLOQUE="$(mktemp)"
trap 'rm -f "$BLOQUE" "$BLOQUE.qsf"' EXIT

n=0
shopt -s nullglob
for f in "$RTL"/*.v; do
    b="$(basename "$f")"
    case "$b" in tb_*) continue ;; esac
    echo "set_global_assignment -name VERILOG_FILE ../rtl/$b" >> "$BLOQUE"
    n=$((n + 1))
done
for f in "$RTL"/*.qip; do
    echo "set_global_assignment -name QIP_FILE ../rtl/$(basename "$f")" >> "$BLOQUE"
done
[ "$n" -gt 0 ] || echo "# (vacío: aún no hay archivos en ../rtl)" >> "$BLOQUE"

awk -v ini="$INI" -v fin="$FIN" -v blq="$BLOQUE" '
    index($0, ini) == 1 { print; while ((getline l < blq) > 0) print l; salto = 1; next }
    index($0, fin) == 1 { salto = 0 }
    !salto { print }
' "$QSF" > "$BLOQUE.qsf"
mv "$BLOQUE.qsf" "$QSF"

echo "Bloque ARCHIVOS RTL actualizado: $n archivo(s) Verilog."
