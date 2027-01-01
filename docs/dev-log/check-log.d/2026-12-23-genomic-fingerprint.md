# 2026-12-23: carry the genomic input fingerprint

## Goal

Carry the engine's `construction_fingerprint` in a genomic fit's provenance.

## Commands and results

| Check | Command | Result |
| :--- | :--- | :--- |
| `test-genomic.R`, live with the matching Julia branch | `testthat::test_file()` | 228 checks, 0 failed, 0 errors, 0 skipped |
| Skip check on the full live suite | `Rscript tools/check_skips.R` | 6,760 checks in 152 files, 0 failed, 0 errors, 8 skipped, all on the list |
| Package check | `rcmdcheck::rcmdcheck(".", args = "--no-manual")` | 0 errors, 0 warnings, 0 notes, without live Julia |

With an engine that lacks the field, R gives `NA` and no error, and the variance components are the same.

## Claim boundary

No estimate, status row or covered count changes.
