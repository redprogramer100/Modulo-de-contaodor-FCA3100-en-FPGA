---
name: compilar-latex
description: Compila la documentación LaTeX del contador FPGA (docs/latex/contador.tex) con xelatex en dos pasadas y la bibliografía. Úsalo cada vez que cambie un capítulo, una figura o la bibliografía.
---

# Compilar la documentación LaTeX

TeX Live 2023 está en `C:/texlive/2023/bin/windows/`. **Siempre dos pasadas de xelatex**: con una
sola, las referencias, el índice y las citas quedan en `??`.

```bash
cd docs/latex
xelatex -interaction=nonstopmode -halt-on-error contador.tex > /dev/null
# si hay citas: biber contador   (o: bibtex contador, según el .tex)
xelatex -interaction=nonstopmode -halt-on-error contador.tex > /dev/null
xelatex -interaction=nonstopmode -halt-on-error contador.tex | tail -5
grep -nE "^! |LaTeX Warning: (Reference|Citation)|undefined" contador.log | head -20
```

- Si la segunda pasada todavía avisa "Label(s) may have changed", haz una tercera.
- Los avisos de "Overfull \hbox" mayores de 10 pt se corrigen, no se dejan.
- El PDF queda en `docs/latex/contador.pdf`. Los auxiliares (`*.aux`, `*.log`, `*.toc`, `*.bbl`,
  `*.bcf`, `*.run.xml`) no se suben al control de versiones.
