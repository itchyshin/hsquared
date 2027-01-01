# Bayesian agreement probe for the HSquared.jl two-trait REML fixture.
# Run from the package root with MCMCglmm and coda installed:
#   Rscript --vanilla data-raw/multivariate-mcmcglmm-agreement-study.R
#
# The conditional check uses the Julia G0 and R0 and MCMCglmm's pedigree
# precision. The posterior comparison estimates both matrices from the data.
# MCMCglmm is not a same-estimand REML comparator. This study
# must not promote V4-MV-REML or change any validation status.
# See docs/design/12-multivariate-comparator-plan.md for the recorded run.

suppressPackageStartupMessages({
  library(MCMCglmm)
  library(coda)
})
source("inst/tools/multivariate_mcmcglmm.R", local = TRUE)

fx <- "tests/testthat/fixtures/phase4_multitrait_parity"
if (!dir.exists(fx)) {
  fx <- "../HSquared.jl/test/fixtures/phase4_multitrait_parity"
}
ref <- mv_read_agreement(fx)

prior <- list(
  G = list(G1 = list(V = diag(2) * 0.02, nu = 3)),
  R = list(V = diag(2) * 0.02, nu = 3)
)

set.seed(20260621)
fit <- MCMCglmm::MCMCglmm(
  cbind(trait1, trait2) ~ trait - 1 + trait:x,
  random = ~ us(trait):animal,
  rcov = ~ us(trait):units,
  family = c("gaussian", "gaussian"),
  data = ref$phe,
  pedigree = ref$ped,
  prior = prior,
  nitt = 50000,
  burnin = 10000,
  thin = 40,
  verbose = FALSE,
  pr = TRUE
)

conditional <- mv_check_reml(ref, fit$ginverse$animal)
post <- mv_posterior(ref, fit)
draws <- coda::as.mcmc(post$draws)
limits <- coda::HPDinterval(draws, prob = 0.95)
target_checks <- mv_hpd_checks(post$target, limits)
comparison <- cbind(
  Julia = post$target,
  posterior_mean = post$mean,
  limits[names(post$target), c("lower", "upper")],
  ESS = coda::effectiveSize(draws)[names(post$target)]
)
delta <- abs(post$mean - post$target)
results <- list(
  `max|dG0|` = max(delta[startsWith(names(delta), "G0_")]),
  `max|dR0|` = max(delta[startsWith(names(delta), "R0_")]),
  `max|dbeta|` = max(delta[startsWith(names(delta), "beta_")]),
  `max|dh2|` = max(delta[startsWith(names(delta), "h2_")]),
  `cor_EBV_trait1` = post$ebv_cor[["trait1"]],
  `cor_EBV_trait2` = post$ebv_cor[["trait2"]],
  `max|dEBV|` = max(abs(post$ebv - ref$ebv)),
  `min_ESS_VCV` = min(coda::effectiveSize(fit$VCV)),
  `min_ESS_Sol` = min(coda::effectiveSize(fit$Sol)),
  `targets_inside_95_HPD` = all(target_checks)
)

cat("MCMCglmm", as.character(packageVersion("MCMCglmm")),
    "and coda", as.character(packageVersion("coda")), "\n")
cat("Absolute differences at Julia's REML estimates (one EM update for G0 and R0)\n")
print(conditional)
cat("\nBayesian agreement with Julia for", nrow(draws), "posterior draws\n")
print(data.frame(round(comparison, 6), inside_95_HPD = target_checks))
cat("\nAgreement summary\n")
for (nm in names(results)) {
  value <- results[[nm]]
  cat(sprintf("  %-24s %s\n", nm, format(value, digits = 6)))
}

invisible(results)
