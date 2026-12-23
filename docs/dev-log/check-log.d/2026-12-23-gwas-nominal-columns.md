# 2026-12-23: `gwas(genome_wide = TRUE)` reports the plain single scan's nominal columns

## Goal

Make the nominal columns beside `genome_wide_p` equal those of plain `method = "single"`, and keep the calibration threshold on the scale of the `lod` column.

## Commands and results

Targeted test files only, macOS, live with the matching HSquared.jl branch. Afterwards, on macOS against the same branch, the full suite ran on the final code: 6,911 checks, 0 failed, 0 errors, 8 allowed skips. `R CMD check` without tests or manual, vignette included, gave 0 errors, 0 warnings and 0 notes.

| Check | Command | Result |
| :--- | :--- | :--- |
| `test-gwas-genome-wide-nominal.R` (new) on the old code | `testthat::test_file()` with `HSQUARED_JULIA_PROJECT` set | 103 checks, 17 failed, 1 error |
| `test-gwas.R` and `test-gwas-genome-wide-fixture-parity.R`, changed tests on the old code | the same | 159 checks, 3 failed; 9 checks, 2 failed |
| The same three files on the new code | the same | 111, 159 and 9 checks, 0 failed, 0 errors; 1 skip in the fixture file (its permutation reference holds only on Julia 1.10) |
| `test-gwas-genome-wide-relatives.R`, `test-coverage-gwas-result.R`, `test-gwas-input-guards.R`, `test-gwas-marker-guards.R`, `test-coverage-gwas-genome-wide-design.R` | the same | 28, 46, 12, 42 and 5 checks, 0 failed |
| `test-package-help-honesty.R`, `test-d41-experimental-honesty.R`, `test-claims-register-a4-c6.R` | the same | 305, 82 and 7 checks, 0 failed |
| The threshold in R and in Julia on 2,997 random inputs, with ties and exact fits | `hs_gwas_lod_threshold()` against `HSquared._gwas_lod_threshold` | largest relative difference 3e-12; the same markers at or above it in all |

## The tie fix

The rows above ran before one more fix. The full Julia suite on 1.12 found three equally associated markers, next to a nearly exact fit, whose LOD scores were rounding noise; one of them missed the reported threshold. Tied markers (within a relative 1e-12) now all reach it when one of them does. The new test for this failed on the old code. `test-gwas-genome-wide-nominal.R` now has 113 checks, 0 failed.

A separate AI agent checked the tie rule on about 60,000 random inputs in R and compared 2,994 inputs between R and Julia, with no wrong selection. R and Julia differ on missing values in the inputs of this internal function, which the engine does not produce.

## What was wrong

The nominal columns used the fit's residual variance alone and left out the animal variance. In 1,000 simulated datasets with no effect (300 unrelated animals, 20 markers, a variance of 1 split in the fit as 0.5 animal and 0.5 residual, 99 permutations, run in HSquared.jl), the share with a `bonferroni_p` of 0.05 or less was 0.492 before and 0.057 after. It was 0.057 for the plain scan and 0.059 for `genome_wide_p`. The Monte Carlo standard error near 0.05 is 0.007. These are new datasets, so the first number differs a little from the 0.480 recorded earlier.

## Claim boundary

This is a behaviour change: seven columns and the calibration threshold of `genome_wide = TRUE` scans have new values. `genome_wide_p` and all other scans keep theirs. The status row keeps its status and the covered count stays 7. Nothing new is claimed about accuracy.
