# After-task: `gwas(genome_wide = TRUE)` reports the plain single scan's nominal columns

## Goal
Correct the ordinary p-values beside `genome_wide_p`. They were far too small. The owner approved the change. HSquared.jl gets the same change.

## Change
- Behaviour change: `se`, `z`, `chisq`, `lod`, `p_value`, `bonferroni_p` and `bh_qvalue` of a `genome_wide = TRUE` scan now equal those of plain `method = "single"` on the same data. They used the fit's residual variance alone, which leaves out the animal variance. They now use each marker regression's own residual variance.
- `genome_wide_p` does not change in any digit for the same seed. The permutation test still runs in the engine at the fit's residual variance.
- `calibration$threshold` moves to the scale of the `lod` column. The engine's threshold t is a chi-square at the residual variance s2, so t * s2 is the sum of squares a marker must explain. For an intercept-only model the threshold for the new column is t * s2 * (n - 2) / (SST - t * s2), divided by 2 log(10). This rises with t, so the markers keep their order.
- `?gwas`, NEWS, two articles and the validation-debt row now describe this. The printed text already said that the nominal columns are not genome-wide calibrated, which is still true, so it did not change.

## Edge cases
- Ties: the two calculations can round differently, so a marker exactly at the threshold could change sides. The threshold is moved by the last digit when needed. Where rounding in the engine had split equally associated markers across its threshold, all of them now reach the reported one.
- Exact fit: when only a marker that fits the phenotype exactly could reach the threshold, it has no finite value on the new scale. The largest number the computer can hold stands for it.
- A new refusal: two records, or a marker regression with no residual variance at all, stop with the text of the plain scan, because the nominal columns do not exist there. Such a call used to run.
- A constant phenotype and a constant marker are refused with the same text as before. Three records is the smallest number that runs.

## Checks
See `docs/dev-log/check-log.d/2026-12-23-gwas-nominal-columns.md`.

## Tests of the tests
The new tests failed on the old code (17 failed checks and 1 error). The checks that `genome_wide_p` equals the engine's passed there.

Two existing tests changed, because they described the old columns:
- `test-gwas.R` expected the nominal columns to move with the supplied residual variance. It now expects them to equal the plain scan's.
- `test-gwas-genome-wide-fixture-parity.R` compared `se`, `chisq` and `p_value` of `gwas()` with the HSquared.jl fixture. It now compares the engine's scan with the fixture, and `gwas()` with the fixture after the change of residual variance. The fixture is unchanged.

## Public claims
None added. The status word and the covered count do not change.

## Known limitations
- The nominal columns are still not genome-wide calibrated.
- `calibration$threshold` is the 95% point of the permutation maxima and is for display. `genome_wide_p` is the decision rule, and the two can disagree close to the limit, as before.
- The full suite and the package check were not run.
- Older than this change, and left for a separate one: in R, the name of a single marker reaches Julia as text and not as a list. A genome-wide scan or a `method = "mixed"` scan of one marker then stops with "marker_ids must have one entry per marker". A plain `method = "single"` scan of one marker runs, and its numbers do not depend on the name, but the `marker` column holds only the first letter ("s" for "snp1"). The code before this change gives the same results. HSquared.jl runs the genome-wide scan of one marker.

Open for the owner, as before: whether `genome_wide = TRUE` should accept a fit that stopped as `unidentified_ridge`. No reported number depends on how the two variances are split any more, so the case for it is stronger.

## Next actions
Merge after the relatives refusal that this branch is stacked on, the HSquared.jl half first.
