# Known-truth recovery study for cbind() + permanent() (hsquared #237).
# Companion to HSquared.jl sim/phase4_multivariate_repeatability_recovery.jl.
#
# Design follows ADEMP (Morris, White & Crowther 2019). Not part of the
# package build (.Rbuildignore'd). Experimental 0.9.0; public_covered_count
# stays 7; this script does not flip a covered row.
#
# A - AIMS
#   Does fit_multivariate_repeatability_reml recover known unstructured G0,
#   P0, and R0 plus per-trait repeatability t, without falling back to
#   animal-only fit_multivariate_reml (which absorbs V_PE into G0)?
#
# D - DATA-GENERATING MECHANISM
#   Half-sib pedigree: 8 sires / 16 dams / 48 offspring, 4 records each.
#   ua ~ N(0, G0 (x) A), upe ~ N(0, P0 (x) I), E ~ N(0, R0 (x) I).
#   Truth: G0 = [[1.0, 0.3], [0.3, 0.8]], P0 = [[0.5, 0.1], [0.1, 0.4]],
#   R0 = [[0.8, 0.15], [0.15, 0.7]].
#
# E - ESTIMANDS
#   Unique G0/P0/R0 elements and per-trait t_k = (Gkk+Pkk)/(Gkk+Pkk+Rkk).
#
# M - METHODS
#   Official screen is the Julia harness (8 seeds 20260926:20260933,
#   warm start at truth, |bias| <= 2*MCSE). This R script records one
#   live cbind()+permanent() fit on seed 20260926 so the R surface is
#   exercised. It must call multivariate_repeatability, never
#   multivariate_reml.
#
# P - PERFORMANCE
#   Screening: |mean(hat)-true| <= 2 * sd(hat)/sqrt(m) on converged seeds.
#   One-seed R fit: convergence, covariance and extractor identities for
#   both traits. With --lme4, independently estimate G0, P0 and R0 by REML.
#   Compare every coefficient and animal effect on the original scale.
#   Absolute limits: 1e-4 for estimates and 1e-6 for the log likelihood.
#   A boundary fit here is not evidence of recovery over repeated samples.
#
# To run:
#   julia --project=/path/to/HSquared.jl \
#     /path/to/HSquared.jl/sim/phase4_multivariate_repeatability_recovery.jl
#   HSQUARED_JULIA_PROJECT=/path/to/HSquared.jl \
#     Rscript data-raw/multivariate-repeatability-recovery-study.R --lme4

suppressWarnings(suppressMessages({
  library(hsquared)
}))

source("tests/testthat/helper-simulation.R")
source("tests/testthat/helper-237-mvpe.R")
source("inst/tools/multivariate_repeatability.R")
compare <- "--lme4" %in% commandArgs(trailingOnly = TRUE)
if (compare) {
  if (!requireNamespace("lme4", quietly = TRUE)) {
    stop("Install lme4 to run the independent REML comparison.", call. = FALSE)
  }
  source("inst/comparator-scripts/lme4/multivariate-animal.R")
}

if (!isTRUE(hsquared:::hs_julia_bridge_available())) {
  stop(
    "Need JuliaCall + julia + HSquared.jl for this recovery study.",
    call. = FALSE
  )
}
hsquared:::hs_julia_setup(hsquared:::hs_default_julia_project())
if (!isTRUE(JuliaCall::julia_eval(
  "isdefined(HSquared, :fit_multivariate_repeatability_reml)"
))) {
  stop("Need fit_multivariate_repeatability_reml (HSquared.jl#398).", call. = FALSE)
}

fx <- hs_237_simulate_mvpe(seed = 20260926L)
fit <- hs_237_fit_mvpe(fx)
traits <- c("y1", "y2")
observed <- mvpe_recovery(fit, fx$ped$id, traits)
cat("R_LIVE_MVPE_RECOVERY\n")
cat(sprintf("target=%s\n", fit$result$diagnostics$target))
cat(sprintf("converged=TRUE iterations=%d\n", fit$result$diagnostics$iterations))
for (key in c("G0", "P0", "R0")) {
  cat(key, "estimate and truth\n")
  truth <- fx$truth[[key]]
  colnames(truth) <- paste0("truth_", traits)
  print(cbind(observed[[key]], truth))
}
print(observed[c("h2", "repeatability", "beta", "loglik")])
if (compare) {
  reference <- mv_lme4_reml(
    fx$ped, fx$dat$id, as.matrix(fx$dat[traits]),
    matrix(1, nrow(fx$dat), dimnames = list(NULL, "(Intercept)")),
    permanent = TRUE
  )
  cat(sprintf(
    "lme4 %s, %d evaluations, singular=%s\n%s\n",
    reference$version, reference$evaluations, reference$singular, reference$message
  ))
  cat("Maximum absolute differences from lme4\n")
  print(mv_lme4_compare(observed, reference, permanent = TRUE))
}
cat(
  "Official 8-seed |bias|<=2*MCSE screen is the Julia harness ",
  "sim/phase4_multivariate_repeatability_recovery.jl (GATE_PASS/FAIL is data).\n",
  sep = ""
)
