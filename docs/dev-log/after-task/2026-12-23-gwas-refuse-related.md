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
A separate reviewer found no wrong refusal or pair in 6,000 random pedigrees, and raised four points. All were reproduced.
- With unrelated animals and one record each, the default REML fit cannot separate the two variances and ends as `unidentified_ridge`, so `gwas()` refuses it as not converged. `?gwas` now says so and shows how to supply the variances. A live test pins both.
- The nominal columns beside `genome_wide_p` use the fit's residual variance alone (see Known limitations). `?gwas` now says not to read significance from them. The numbers are not changed.
- The text printed after a plain `method = "single"` scan recommended `genome_wide = TRUE` without the limit. It now names it.
- `validation_reference` in the calibration metadata now names unrelated animals with one record each.

The tests for the last two failed before the fix (2 checks). The tests for the first two describe behaviour that did not change, so they passed before it.

## Public claims
None added. One claim is narrowed.

## Known limitations
Relatives missing from the pedigree are not detected. There is still no genome-wide calibration for related animals or repeated records.

Two decisions are open for the owner:
- Whether `genome_wide = TRUE` should accept a fit that stopped as `unidentified_ridge`. `genome_wide_p` does not depend on the residual variance, but the default fit of the only allowed kind of data is refused today unless the variances are supplied.
- Whether the nominal columns of a `genome_wide = TRUE` scan should use each marker regression's own residual variance, as plain `method = "single"` does. In 1,000 datasets with no effect (300 unrelated animals, 20 markers, variance split 0.5/0.5 in the fit), 0.480 had a `bonferroni_p` of 0.05 or less, against 0.052 for the plain scan and 0.047 for `genome_wide_p`. This defect is older than this change.

## Next actions
The coordinator runs the full suite and the package check, and compares the message and printed text with HSquared.jl.
