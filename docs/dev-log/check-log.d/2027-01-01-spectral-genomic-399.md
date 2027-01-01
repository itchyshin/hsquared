# 2027-01-01 spectral switch on the genomic bridge route (hsquared#399) [R]

Branch `claude/spectral-genomic-bridge-399`, against HSquared.jl
`claude/spectral-genomic-boundary-399` at `945c447e7`. Julia 1.13.0, macOS arm64.

- Change: `hs_fit_julia_genomic_payload()` reads the prototype option
  `hsquared.genomic_solver` (`"ai_reml"` default, or `"spectral"`) and passes
  `solver = :spectral` to the engine's boundary wrapper. Not a public control.
  Default behaviour is unchanged.
- `HSQUARED_JULIA_PROJECT=<twin> HSQUARED_REQUIRE_BRIDGE=true Rscript tools/check_skips.R`:
  7,207 expectations in 157 files, 0 failures, 0 errors, 8 skips, all allowed.
  Exit 0. (That run used the twin's working tree before it was committed; the
  committed source is the same.)
- New `tests/testthat/test-genomic-spectral-399.R`, live: 59 passes.
  `test-genomic.R` live: 212 passes. `test-v07-genomic-boundary-oracle.R`: 63.
- `Rscript dev-test/genomic-sim/compare-spectral-399.R`, output in
  `compare-spectral-399-log.txt`: seed-1 panel (2,000 animals, 10,000 markers),
  whole call 12.92 s to 7.55 s (medians of three warm runs, 8 BLAS threads).
  Interior fits: variances agree to 5e-8, log-likelihood to 3e-12, h2 SE to
  4e-10 (AI) and 4e-8 (observed), breeding values to 1.3e-7. Four lower-boundary
  and one upper-boundary fits are identical to the default route.
- One-thread stage timings: `profile-spectral-399-log-1thread.txt`. Same as with
  eight threads (whole call 13.03 s, boundary-certified fit 7.81 s).
- Not run: `R CMD check`, `pkgdown::check_pkgdown()`, `air format .` (`air` is
  not installed here). No roxygen change, so `devtools::document()` was not run.
- Exploratory timing on one data set and one machine. No default, status or
  claim changed; `public_covered_count` stays 7.
- Overlaps draft #421 (`R/genomic-spectral.R`), found after the prototype was
  written. The owners choose between the two designs.
