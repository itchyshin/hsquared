# Rscript data-raw/multivariate-repeatability-comparator-study.R [--reference-only]
# Set HSQUARED_JULIA_PROJECT to the HSquared.jl environment. Seed 20260926
# has a near-rank-one permanent covariance. A converged unconstrained
# estimate with a negative eigenvalue cannot validate this model.
#
# The default requires both comparisons. --reference-only checks Julia
# against constrained R REML and supplies no external comparator evidence.
args <- commandArgs(trailingOnly = TRUE)
if (length(args) && !identical(args, "--reference-only")) {
  stop("The only optional argument is --reference-only.", call. = FALSE)
}
suppressPackageStartupMessages({
  library(hsquared)
  library(nadiv)
})
source("tests/testthat/helper-simulation.R")
source("tests/testthat/helper-237-mvpe.R")
source("inst/tools/multivariate_sommer.R")
source("inst/tools/multivariate_reml_reference.R")

fx <- hs_237_simulate_mvpe(seed = 20260926L)
engine <- hs_237_fit_mvpe(fx)
stopifnot(identical(engine$spec$target, "multivariate_repeatability"))
target <- mv_pe_target(engine$result, fx$ped$id)
A <- as.matrix(nadiv::makeA(fx$ped))
A <- A[fx$ped$id, fx$ped$id]
reference <- mv_reml_reference(
  as.matrix(fx$dat[c("y1", "y2")]),
  matrix(1, nrow(fx$dat), 1L, dimnames = list(NULL, "(Intercept)")),
  fx$dat$id, A, permanent = TRUE
)
cat("Julia", engine$result$diagnostics$target, "vs constrained R REML\n")
cat("Maximum absolute differences for seed 20260926, complete records\n")
reference_delta <- mv_compare(target, reference)
print(reference_delta)

if (identical(args, "--reference-only")) {
  cat("Reference only. No sommer comparison requested.\n")
} else {
  suppressPackageStartupMessages(library(sommer))
  fit <- hs_237_sommer_mvpe(fx)$fit
  cat("sommer", as.character(packageVersion("sommer")),
    "method", fit$method, "converged", fit$convergence,
    "iterations", ncol(fit$monitor), "\n")
  print(fit$sigma)
  observed <- tryCatch(
    mv_sommer_estimates(fit, target),
    error = function(e) stop("Cannot use the sommer fit. ", conditionMessage(e),
      " The constrained R comparison is separate.", call. = FALSE)
  )
  cat("sommer vs Julia, maximum absolute differences, raw log likelihoods excluded\n")
  sommer_delta <- mv_compare(target, observed)
  print(sommer_delta)
}
