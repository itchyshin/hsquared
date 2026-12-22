# After-task: R backlog batch

## Goal
Land sixteen reviewed draft PRs and the open handover PR in one checked batch, so CI runs once.

## Change
- Bug fixes: #401 (AIC guard for multivariate responses), #402 (evolvability directions with extreme entries), #393 (random-regression response rescaling).
- Behaviour change: #403, a bare `(1 | group)` beside `permanent()`, `common_env()` or `maternal_genetic()` is now an error instead of being dropped silently.
- R-versus-Julia value pins: #382, #383, #384, #385, #387, #388, #389, #390, #391, #392.
- Documentation: #381 (0.9.0 is on CRAN), #396, #397, #398.

## What changed relative to the original PRs
- **#396.** Its replacement kernel (equal relationships for all pairs) still could not separate the two variances when the model has an intercept. The example now builds `G` from markers. The test runs the article's own code and checks that relationships differ on contrasts of the records.
- **#390.** The test compared Julia with formulas written in the test. It now goes through the R command builder and normalizer, and a changed value must be rejected.
- **#382.** The fixture check always skipped in CI. It now finds the engine through `HSQUARED_JULIA_PROJECT`, which the existing live-Julia job already sets, and stops if the fixtures are missing there. No workflow changed.
- **#398.** The SE difference from ASReml-R is -0.5% to +5.4%, not "2-7% wider". `NEWS.md` is corrected and the handover has an addendum.

## Checks
See the check-log entry of the same date.

## Tests of the tests
The kernel check fails for `G = I` and for the equicorrelated kernel. The cell 28 check rejects a value changed by one part in a million.

## Review
Each PR was triaged and re-checked by a second reviewer. A separate review (Gauss lens, run as an agent) approved the changes made here.

## Public claims
Three factual corrections: CRAN availability, the SE difference, and the `se_method` help text, which now names ASReml-R as the only program tested (owner approved, 2026-12-22). `public_covered_count` stays 7.

## Known limitations
The ASReml-R match for AI standard errors rests on one data set.

## Next actions
None. #394 and #395 were closed.
