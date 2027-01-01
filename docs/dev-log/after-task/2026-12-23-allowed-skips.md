# After-task: a list of allowed test skips, and a help note on covariance standard errors

## Goal
Replace the rule "no skipped tests", which could not be met, with a list of allowed skips. Tell R users about a change in the engine's covariance standard errors. The owner approved both on 2026-12-23.

## Change
- `tools/allowed-skips.tsv` names the eight deliberate skips in a live run, each with its reason.
- `Rscript tools/check_skips.R` runs the suite with the engine required. It fails on an unlisted skip, a different reason, a repeated skip, a listed test that no longer skips, a failure, an error, a test file with no results, or fewer than 6,400 checks.
- The help for `covariance_standard_errors()` and `variance_component_standard_errors()` and the article on current limits describe the new step in HSquared.jl#517 and where these standard errors stay unreliable.

## Checks
Live run by the plain command: 6,749 checks in 152 files, 0 failed, 0 errors, 8 skipped, exit status 0. Package check result: see the check-log entry for the `gwas()` change of the same date.

## Tests of the tests
The script tests itself at every start with made-up results for each kind of failure. With the saved results of a real run, removing 20 test files, repeating a skip or loosening a pattern each gives exit status 1.

## Review
A separate AI agent found that the first version still passed when 20 test files were missing, accepted a loose pattern, and failed when run by its plain name. All are fixed. On the recheck it agreed to merge.

## Public claims
None added.

## Known limitations
- The list is for current Julia. On Julia 1.10 one listed test runs, so the check would report a stale entry.
- One listed skip marks a real gap: there is no live bridge test of the variational non-Gaussian fit.
- The three placeholder tests in `test-engine-julia-parity-smoke.R` never run. Other tests cover those routes.

## Next actions
None for this change.
