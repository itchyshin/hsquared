# 2026-12-23: `gwas(genome_wide = TRUE)` refuses related animals and repeated records

## Goal

Stop the genome-wide permutation test running where it reports too many false positives.

## Commands and results

| Check | Command | Result |
| :--- | :--- | :--- |
| New test file on the old code | `testthat::test_file()` on `test-gwas-genome-wide-relatives.R` | 26 checks, 19 failed |
| New test file on the new code | the same | 26 checks, 0 failed, 0 skipped |
| `test-gwas.R`, live with the matching Julia branch | `testthat::test_file()` with `HSQUARED_JULIA_PROJECT` set | 153 checks, 0 failed, 0 errors, 0 skipped |
| Other `gwas` test files, live | the same | input guards 12, marker guards 42, design 5 and result 46 checks, 0 failed; fixture parity 7 checks, 0 failed, 1 skipped (its permutation reference holds only on Julia 1.10) |
| After the review: `test-gwas.R` and `test-gwas-genome-wide-relatives.R`, live, new tests on the code before the repair | the same | 158 checks, 1 failed; 28 checks, 1 failed |
| The same two files after the repair, live | the same | 158 and 28 checks, 0 failed, 0 errors, 0 skipped |
| `test-coverage-gwas-result.R`, `test-gwas-marker-guards.R`, `test-package-help-honesty.R`, `test-d41-experimental-honesty.R`, `test-claims-register-a4-c6.R` after the repair | the same | 46, 42, 305, 82 and 7 checks, 0 failed |
| After the second review (line wrapping in NEWS and two articles only): `test-package-help-honesty.R`, `test-gwas-genome-wide-relatives.R` | the same | 305 and 28 checks, 0 failed |
| Time of the new check, 100,000 animals | `system.time()` on the check alone | 0.55 s or less on six pedigree shapes |

Afterwards, on macOS against the matching HSquared.jl branch: the full suite ran 6,795 checks with 0 failed, 0 errors and 8 allowed skips. `R CMD check` without tests, vignettes or manual gave 0 errors, 0 warnings and 0 notes.

## What was wrong

The permutation test treats records as interchangeable. In a simulation of 1,000 datasets per case (300 records, 300 markers with no effect, 199 permutations, nominal level 0.05) the share of datasets with a false positive was 0.044 for unrelated animals, 0.509 for full sibs at heritability 0.6, 0.127 for paternal half sibs at heritability 0.6, and 0.955 for unrelated animals with 3 records each at an animal variance share of 0.6.

## Claim boundary

This is a behaviour change: calls that used to run now stop. The two status rows keep their status and get a narrower scope. The covered count stays 7. Nothing is claimed about the calibration, accuracy or speed of the scans that remain.
