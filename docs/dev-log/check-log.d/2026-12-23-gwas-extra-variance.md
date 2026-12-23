# 2026-12-23: `gwas()` refuses a fit with an ignored variance

## Goal

Stop `gwas()` scanning a fit whose extra variance it would ignore.

## Commands and results

| Check | Command | Result |
| :--- | :--- | :--- |
| `test-gwas.R`, live with the matching Julia branch | `testthat::test_file()` with `HSQUARED_JULIA_PROJECT` set | 151 expectations, 0 failed, 0 errors, 0 skipped |
| Full suite, live | `testthat::test_local()` with the bridge required | 6,749 checks, 0 failed, 0 errors, 8 skipped, all on the list in `tools/allowed-skips.tsv` |
| Package check, without live Julia | `rcmdcheck::rcmdcheck(".", args = "--no-manual")` | 0 errors, 0 warnings, 0 notes, with the skip list and the standard-error help note included |

## What was wrong

`gwas()` read only the `animal` and `residual` variances. On one simulated repeatability fit (60 animals, 180 records) the standard errors were about one third of those from the animal-only fit, and a marker with no effect scored p = 5e-8.

## Claim boundary

This is a refusal and a clearer message. No estimate, status row or covered count changes, and nothing is claimed about the calibration of the scans that remain.
