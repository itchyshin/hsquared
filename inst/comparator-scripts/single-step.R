#!/usr/bin/env Rscript
# Run from the source root with hsquared installed and HSQUARED_JULIA_PROJECT
# set. This checks one interior REML example, not recovery or calibration.
# Rscript inst/comparator-scripts/single-step.R [--lme4]

ss_example <- function() {
  # Seven genotypes in a different order from the pedigree. Animal s1 has
  # no records, e has one unknown parent, and f has related parents.
  ped <- data.frame(
    id = c("s1", "d1", "s2", "d2", "a", "b", "c", "d", "e", "f", "g", "h"),
    sire = c(rep(NA, 4), "s1", "s1", "s1", "s2", "s2", "a", "a", "b"),
    dam = c(rep(NA, 4), "d1", "d1", "d2", "d1", NA, "c", "d", "e")
  )
  markers <- rbind(
    g = c(2, 1, 0, 0, 1), s2 = c(1, 2, 0, 2, 0), c = c(0, 1, 2, 1, 0),
    f = c(1, 0, 1, 0, 1), a = c(2, 0, 1, 1, 1), d1 = c(0, 2, 1, 1, 2),
    h = c(0, 0, 0, 2, 1)
  )
  colnames(markers) <- paste0("m", 1:5)
  group <- c(a = "", b = "", c = "", d = "", e = "south", f = "", g = "", h = "",
             s1 = "north", s2 = "south", d1 = "south", d2 = "north")
  labels <- c("south", "north")
  Gamma <- matrix(c(0.45, 0.08, 0.08, 0.15), 2, dimnames = list(labels, labels))
  data <- data.frame(
    id = c("c", "d2", "b", "g", "e", "h", "s2", "d1", "f", "a", "d", "g",
           "e", "h", "a", "c", "b", "d", "d1", "f", "s2", "a", "g"),
    x = c(0, 1, 2, -1, 0, -2, 2, 1, -1, 0, 1, 0, 2, 1, 2, 1, 0, 0, -1, 1, 0, -1, 1),
    y = c(1.4, 5.8, 3.6, 4.1, 4.1, 0.5, 6, 3.0, 1.0, 4.0, 3.4, 3.5,
          4.1, 2.5, 5.4, 2.1, 2.8, 3.3, 2.9, 3.1, 4.3, 2.4, 5.6)
  )
  list(ped = ped, markers = markers, data = data, group = group, Gamma = Gamma,
       tau = 1.15, omega = 0.85, blend_weight = 0.2, ridge = 0.06)
}

ss_fit <- function(z, mf, Hinv = NULL) {
  if (!is.null(Hinv)) {
    target <- "single_step"
    formula <- y ~ x + single_step(1 | id, Hinv = Hinv)
  } else if (mf) {
    target <- "metafounder_single_step"
    formula <- y ~ x + single_step(
      1 | id, pedigree = z$ped, markers = z$markers, group = z$group,
      Gamma = z$Gamma, tau = z$tau, omega = z$omega,
      blend_weight = z$blend_weight, ridge = z$ridge
    )
  } else {
    target <- "single_step_construct"
    formula <- y ~ x + single_step(
      1 | id, pedigree = z$ped, markers = z$markers, tau = z$tau,
      omega = z$omega, blend_weight = z$blend_weight, ridge = z$ridge
    )
  }
  hsquared::hsquared(
    formula, data = z$data, REML = TRUE,
    control = hsquared::hs_control(
      engine = "julia", engine_control = list(target = target, iterations = 300L)
    )
  )
}

ss_check <- function(fit, ref) {
  if (!isTRUE(fit$result$converged)) stop("The single-step fit did not converge.")
  ll <- stats::logLik(fit)
  if (!identical(fit$spec$method, "REML") ||
      stats::nobs(fit) != length(ref$fitted) ||
      attr(ll, "nobs") != length(ref$fitted) ||
      attr(ll, "df") != length(ref$beta) + 2L) {
    stop("Check the REML method, observation count and logLik degrees of freedom.")
  }
  component <- if (fit$spec$target == "metafounder_single_step") {
    "metafounder_single_step"
  } else {
    "single_step"
  }
  vc <- hsquared::variance_components(fit)
  h2 <- hsquared::heritability(fit)
  by_id <- function(table) stats::setNames(table$value, table$id)
  c(
    variance = ss_errors(
      stats::setNames(c(ref$va, ref$ve), c(component, "residual")),
      stats::setNames(vc$estimate, vc$component), "variance"
    ),
    h2 = ss_errors(
      stats::setNames(ref$va / (ref$va + ref$ve), component),
      stats::setNames(h2$estimate, h2$term), "heritability"
    ),
    logLik = ss_errors(ref$loglik, as.numeric(ll), "logLik", 1e-8),
    beta = ss_errors(ref$beta, hsquared::fixef(fit), "beta"),
    EBV = ss_errors(ref$ebv, by_id(hsquared::breeding_values(fit)), "EBV"),
    PEV = ss_errors(ref$pev, by_id(hsquared::prediction_error_variance(fit)), "PEV"),
    reliability = ss_errors(ref$reliability, by_id(hsquared::reliability(fit)), "reliability"),
    accuracy = ss_errors(sqrt(ref$reliability), by_id(hsquared::accuracy(fit)), "accuracy"),
    fitted = ss_errors(ref$fitted, stats::fitted(fit), "fitted"),
    residuals = ss_errors(ref$residuals, stats::residuals(fit), "residuals")
  )
}

# lme4 estimates a single random-intercept variance. Replace its incidence
# matrix Z by Z L, with L L' = H for animals with records. Map the fitted
# independent effects back to all pedigree animals by conditional expectation.
ss_lme4 <- function(z, ref) {
  lf <- lme4::lFormula(y ~ x + (1 | id), data = z$data, REML = TRUE)
  ids <- levels(lf$reTrms$flist$id)
  U <- chol(ref$H[ids, ids])
  lf$reTrms$Zt <- methods::as(U %*% lf$reTrms$Zt, "CsparseMatrix")
  dev <- do.call(lme4::mkLmerDevfun, lf)
  opt <- lme4::optimizeLmer(dev)
  if (opt$conv != 0L) stop("lme4 failed to converge.")
  fit <- lme4::mkMerMod(environment(dev), opt, lf$reTrms, lf$fr)
  b <- as.numeric(lme4::getME(fit, "b"))
  ebv <- drop(ref$H[, ids] %*% backsolve(U, b))
  ve <- stats::sigma(fit)^2
  va <- ve * unname(lme4::getME(fit, "theta"))^2
  c(
    variance = ss_errors(c(ref$va, ref$ve), c(va, ve), "lme4 variance"),
    logLik = ss_errors(ref$loglik, as.numeric(stats::logLik(fit)), "lme4 logLik", 1e-8),
    beta = ss_errors(ref$beta, lme4::fixef(fit), "lme4 beta"),
    EBV = ss_errors(ref$ebv, ebv, "lme4 EBV"),
    fitted = ss_errors(ref$fitted, stats::fitted(fit), "lme4 fitted")
  )
}

if (sys.nframe() == 0L) {
  source("inst/tools/single_step_reml_reference.R")
  z <- ss_example()
  compare_lme4 <- "--lme4" %in% commandArgs(trailingOnly = TRUE)
  if (compare_lme4) cat("lme4", as.character(utils::packageVersion("lme4")), "\n")
  for (mf in c(FALSE, TRUE)) {
    ref <- ss_reference(z, mf)
    ids <- rev(rownames(ref$H))
    cat(if (mf) "Metafounders" else "Ordinary pedigree", "maximum absolute errors\n")
    print(rbind(
      constructed = ss_check(ss_fit(z, mf), ref),
      supplied = ss_check(ss_fit(z, mf, solve(ref$H[ids, ids])), ref)
    ))
    if (compare_lme4) print(ss_lme4(z, ref))
  }
}
