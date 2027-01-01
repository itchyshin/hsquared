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

## 2027-01-02 three designs on one host

Engine: a scratch worktree with HSquared.jl#548 and #531 merged (not pushed).
Scripts and output: `dev-test/genomic-sim/three-designs-399*.R`,
`three-designs-399-log.txt`. Seed-1 panel, medians of five warm runs, 8 BLAS
threads.

- Fit stage in Julia: current wrapper 7.64 s; switch (#548) 2.61 s; #421
  candidate, emulated from its steps, 3.35 s; #531 `fit_genomic_spectral_reml`
  0.90 s including SEs and BLUPs but no boundary record or provenance check;
  existing #453 solver without checks 0.63 s.
- Whole R call: default 12.48 s; switch 7.37 s; #421's own harness candidate
  8.08 s (five runs, all `matched`, no mismatches).
- Inside the switch: precheck 0.34 s, profile 0.70 s, finite-difference gradient
  check 1.28 s, final likelihood 0.29 s.
- Against the default wrapper fit: switch |dVa| 2.5e-8, |dloglik| 2.7e-12; #531
  |dVa| 3.7e-13, |dloglik| 1.4e-12, BLUPs 9e-13, SEs equal to eight digits under
  both information choices.
- `test/test_w41_issue_399_spectral_genomic_reml.jl` (#531): 139/139 here.
- Live R suite with `options(hsquared.genomic_solver = "spectral")` forced through
  `R_PROFILE_USER`: 7,207 expectations, 0 failures, 0 errors, 8 allowed skips.
  The option was confirmed active; the number of fits that actually took the
  spectral path in that run was not counted.
- One data set, one machine. Nothing here changes a default.

## 2027-01-02 spectral becomes the default for eligible genomic fits

Approved by Szymek on 2027-01-02; still a draft for Gauss and Hopper review and
Shinichi's sign-off, because it changes what a covered route reports at about
the eighth digit.

- The prototype option `hsquared.genomic_solver` is gone. New
  `engine_control = list(genomic_solver = "spectral" | "ai_reml")`, honoured by
  `target = "genomic"` only. Default `"spectral"`; supplying `initial` or
  `iterations` without naming a solver selects `"ai_reml"`. An engine without the
  `solver` keyword falls back to AI-REML, and errors only when `"spectral"` was
  named. The engine keyword's own default stays `:ai_reml`; the choice is made in
  the R route and mirrored in the Julia route.
- `result$diagnostics$genomic_solver` (shown by `fit_diagnostics()`) records the
  solver that produced the fit.
- `devtools::document()`: only `man/hs_control.Rd` changed.
- `tools/check_skips.R` live against the twin branch working tree: 7,219
  expectations in 157 files, 0 failures, 0 errors, 8 allowed skips. Exit 0.
- Focused live: `test-genomic-spectral-399.R` 71 passes, `test-genomic.R` 212,
  `test-v07-genomic-boundary-oracle.R` 63.
- Not run: `R CMD check`, `pkgdown::check_pkgdown()`, `air format .`.
- `public_covered_count` stays 7. NEWS carries a behaviour-change entry.
