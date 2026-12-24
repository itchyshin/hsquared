# 2026-12-23: gwas() with one marker

## Goal

Let `gwas()` scan a single marker and show its whole name.

## Cause

JuliaCall turns a character vector of length one into a plain Julia string. The engine then counted its letters as marker names, or took the first letter as the name. `hs_julia_assign_strings()` puts the string back into a vector.

## Commands and results

| Check | Result |
| :--- | :--- |
| `test-gwas-one-marker.R` on the code before the fix, live Julia | 5 fail, 2 pass |
| `test-gwas-one-marker.R` on the fixed code, live Julia | 12 pass, 0 fail |
| One marker against the same marker in a scan of two, `single` and `mixed` | every column that does not depend on the number of markers agrees to 1e-12 |

The full R suite and `R CMD check` have not been run on this change yet.

## Claim boundary

No other scan changes. `loco` still refuses one marker, because it needs two groups. No status word changed and the covered count stays 7.
