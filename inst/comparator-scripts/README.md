# Compare two-trait animal models

The Phase 4 fixture has 80 paired records on 20 animals. Both traits have an
intercept and a slope for `x`. The genetic and residual covariance matrices
each have three free entries. The Julia estimates are in
`tests/testthat/fixtures/phase4_multitrait_parity/expected_*.csv`.

## Run BLUPF90+ from the repository root

The preparation script checks the input without writing files when you omit
`--write`. Use a fresh output directory for each fit. The following commands
use the neutral starting matrices from the HSquared.jl comparison. Their
off-diagonal entries are nonzero so the fit can estimate both covariances.
The default `--start=target` starts at the Julia estimates to reproduce the
Julia input files.

```sh
set -e
out=$(mktemp -d)
echo "Comparison directory is $out"
Rscript inst/comparator-scripts/blupf90/prepare-multivariate-animal.R \
  --write="$out" --start=neutral
(
  cd "$out"
  renumf90 multivariate-animal.renf90
  test -s renf90.par && test -s renf90.dat && test -s renadd03.ped || exit 1
  blupf90+ renf90.par
)
Rscript -e '
  source("inst/comparator-scripts/blupf90/compare-multivariate-animal.R")
  path <- commandArgs(TRUE)[1]
  run <- compare_multivariate_animal(path)
  print(run[c("version", "rounds", "convergence")])
  write.csv(run$summary, file.path(path, "comparison.csv"), row.names = FALSE)
  stopifnot(all(run$summary$verdict == "pass"))
' "$out"
```

Check the generated files even if RENUMF90 exits successfully. For a direct
run, replace the three commands after `cd` with
`blupf90+ multivariate-animal.par` and pass `renumbered = FALSE` to
`compare_multivariate_animal()`. The reader expects the output layout of
BLUPF90+ 2.60. It reads the final estimates from `blupf90.log` and matches
`solutions` to animal IDs through `animal_id_map.csv`. With RENUMF90 1.166
it first uses columns 1 and 10 of `renadd03.ped` to recover the input codes.

## Interpret the comparison

The final convergence criterion must be at most 1e-10. The table compares
six covariance entries, two heritabilities, four fixed effects and all 40
breeding values to the Julia fixture. The absolute tolerance is 1e-4 because
a tolerance of 1e-3 would accept zero for the residual covariance of 0.000308.
The two breeding-value correlations must each reach 0.999. Inspect the run
for warnings before interpreting the results. The table compares point estimates
and leaves each program's likelihood on its reported scale.

`hsquared_targets.csv` records the Julia covariance estimates regardless of
the starting values. A match on this fixture says nothing about interval
coverage or recovery across populations. Record versions, input checksums,
convergence, estimates and review under `docs/dev-log/comparator-runs/` before
changing a public validation claim.

## ASReml-R

`asreml/multivariate-animal.R` prepares the same fixture. Use `--run` only
on a machine with a licensed ASReml-R installation.
