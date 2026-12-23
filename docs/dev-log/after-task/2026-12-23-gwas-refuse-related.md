# After-task: `gwas(genome_wide = TRUE)` refuses related animals and repeated records

## Goal
Stop a permutation test that reports too many false positives with related animals or repeated records. The owner approved the change. HSquared.jl gets the same change.

## Change
- Behaviour change: calls that used to run now stop. `gwas(method = "single", genome_wide = TRUE)` refuses a fit where an animal has more than one record, or where two animals with records share an ancestor or one is an ancestor of the other in the fit's pedigree. The message names the first such pair in record order.
- The check walks ancestor lines in R. It needs no relationship matrix and no Julia call, and it ignores the estimated animal variance.
- The printed result, `?gwas`, two articles and the two status rows now say that the calibration is for unrelated animals with one record each.
- `gwas()` without `genome_wide` is unchanged.

## Checks
See `docs/dev-log/check-log.d/2026-12-23-gwas-refuse-related.md`.

## Tests of the tests
The new tests failed on the old code (19 of 26 checks). The checks that passed there are the cases that must stay allowed.

One existing test changed. The live genome-wide scan used related animals (parents and offspring recorded). It now uses 20 unrelated animals with supplied variances, because one record per animal with no relatives cannot separate the animal and residual variances. Its expectations are the same. The related fit it used before is now expected to be refused.

## Review
None yet by a separate reviewer.

## Public claims
None added. One claim is narrowed.

## Known limitations
Relatives missing from the pedigree are not detected. There is still no genome-wide calibration for related animals or repeated records.

## Next actions
The coordinator runs the full suite and the package check, and compares the message and printed text with HSquared.jl.
