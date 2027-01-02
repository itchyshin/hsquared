# Calibrated pedigree confidence sets in R

## Goal and implementation

For a Gaussian trait with one record per animal, use `calibrated_confset`
to test proposed values of additive variance or narrow-sense heritability.
The user supplies the relationship matrix in record order. For two traits,
`calibrated_correlation_set` fits a joint model with a common design.
The two new functions are experimental. Existing fitted-model intervals
keep their defaults.

## Checks and controls

The implementations in `R/calibrated-confset.R` and
`R/calibrated-correlation.R` use the pedigree REML calculations in this
change. The [check log](../check-log.d/2026-12-31-calibrated-likelihood-435.md)
covers the installed package and the separate live bridge. With the same
simulated responses, R and Julia gave the same decisions on ten univariate
candidates and five correlations.

The checks in `tests/testthat/test-calibrated-confset.R` distinguish a
flat response from a zero heritability estimate. With no total variance,
there is no fraction to estimate. With no structured variance in either
trait, the genetic correlation is undefined. The four-pair test also recovers
the known correlation 8/√221.

## Review and limitations

A standard R package check can skip live Julia tests. The separate bridge
check required Julia and checked every skip against its allowed list. On
Linux this required preloading the stack unwinding library that ships with
Julia for that process. The reference index now lists both functions.

Issue #435 remains open for independent coverage, width and availability
checks. This computation conditions on the specified model. It does not
propagate model selection uncertainty or resolve the upper tail beyond a
finite variance grid.
