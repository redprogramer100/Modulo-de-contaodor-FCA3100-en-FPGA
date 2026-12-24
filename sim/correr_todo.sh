#!/usr/bin/env bash
# correr_todo.sh: compila rtl/ y corre cada sim/tb_*.v en ModelSim ASE (Quartus 13.0).
# Imprime una tabla "banco | PASA/FALLA" y sale con codigo 1 si alguno falla.
# Un banco que no imprime "RESULTADO:" (o que tiene errores de compilacion) cuenta como FALLA.
# Uso: bash sim/correr_todo.sh [tb_x ...]     (sin argumentos: todos)
# Variable LIB: nombre de la libreria de ModelSim (por defecto work).
set -u
MS=${MS:-/c/altera/13.0/modelsim_ase/win32aloem}
LIB=${LIB:-work}
DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR" || exit 2

if [ $# -gt 0 ]; then
    BANCOS="$*"
else
    BANCOS=$(ls tb_*.v 2>/dev/null | sed 's/\.v$//')
fi
[ -z "$BANCOS" ] && { echo "no hay bancos tb_*.v en $DIR"; exit 2; }

"$MS/vlib" "$LIB" >/dev/null 2>&1
declare -a RES
fallas=0
for tb in $BANCOS; do
    tb=${tb%.v}
    log="log_${tb}.txt"
    echo "=== $tb"
    t0=$(date +%s)
    if ! "$MS/vlog" -work "$LIB" +define+SIMULACION +incdir+../rtl/gen ../rtl/*.v "$tb.v" > "$log" 2>&1 \
       || grep -qE "^\*\* Error" "$log"; then
        grep -E "^\*\* Error" "$log" | head -5
        RES+=("$tb | FALLA (compilacion)")
        fallas=$((fallas + 1))
        continue
    fi
    "$MS/vsim" -c -lib "$LIB" -do "run -all; quit -f" "$LIB.$tb" >> "$log" 2>&1
    t1=$(date +%s)
    res=$(grep -E "RESULTADO:" "$log" | tail -1 | sed 's/^# *//')
    if echo "$res" | grep -q "RESULTADO: PASA" && ! grep -qE "^# \*\* (Error|Fatal)" "$log"; then
        RES+=("$tb | PASA ($((t1 - t0)) s)")
    else
        [ -z "$res" ] && res="sin RESULTADO (colgado o error)"
        RES+=("$tb | FALLA: $res ($((t1 - t0)) s)")
        fallas=$((fallas + 1))
    fi
    echo "    $res"
done

echo
echo "banco | resultado"
echo "------|----------"
for r in "${RES[@]}"; do echo "$r"; done
[ $fallas -eq 0 ] && exit 0 || exit 1
