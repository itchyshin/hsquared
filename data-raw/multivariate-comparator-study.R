# Run from the hsquared root with Rscript data-raw/multivariate-comparator-study.R.
# Phase 4, two traits, 20 animals, 80 complete records. Compare full G0 and
# full R0, including the small nonzero residual covariance. The two studies
# use the same R reference, but only this fixture has a signed-off sommer
# tolerance (docs/design/23-comparator-policy.md).
# The original sommer 4.4.5 comparison found max |difference| < 8e-5
# across G0, R0, beta, h2 and the 40 EBVs. Correlations alone would miss
# a shift of every EBV by the same amount.
suppressPackageStartupMessages({
  library(sommer)
  library(nadiv)
})
source("inst/tools/multivariate_sommer.R")
source("inst/tools/multivariate_reml_reference.R")

# Use the R copy of the serialized HSquared.jl fixture. A sibling checkout
# could have a different target or be missing altogether.
fx <- mv_phase4("tests/testthat/fixtures/phase4_multitrait_parity")
target <- fx$target
# Some parents appear in both roles across different matings, hence
# nadiv's warning. No record has the same parent in both positions.
A <- as.matrix(nadiv::makeA(fx$ped))
A <- A[fx$ped$id, fx$ped$id]
phe <- fx$data
phe$animal <- factor(phe$animal, levels = rownames(A))

reference <- mv_reml_reference(
  as.matrix(phe[c("trait1", "trait2")]),
  cbind(Intercept = 1, x = phe$x), phe$animal, A
)
cat("Phase 4, complete records, maximum absolute differences from Julia\n")
cat("Independent R REML, including the restricted log likelihood\n")
reference_delta <- mv_compare(target, reference)
print(reference_delta)

fit <- sommer::mmer(
  cbind(trait1, trait2) ~ x,
  random = ~ vsr(animal, Gu = A, Gtc = unsm(2)),
  rcov = ~ vsr(units, Gtc = unsm(2)),
  data = phe,
  dateWarning = FALSE,
  verbose = FALSE
)
cat("sommer", as.character(packageVersion("sommer")),
  "method", fit$method, "converged", fit$convergence,
  "iterations", ncol(fit$monitor), "\n")
observed <- mv_sommer_estimates(fit, target)
for (key in c("G0", "R0", "beta", "h2")) {
  cat(key, "sommer\n")
  print(observed[[key]])
  cat(key, "Julia\n")
  print(target[[key]])
}
cat("EBV correlations by trait\n")
print(diag(cor(observed$ebv, target$ebv)))
cat("sommer vs Julia, absolute limit 1e-4, raw log likelihoods excluded\n")
results <- mv_compare(target, observed)
print(results)
invisible(results)
