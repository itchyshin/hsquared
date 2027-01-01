# Checks for the intercept-only multivariate repeatability study. Keep the
# R extractor checks independent of the optional external REML comparator.
mvpe_recovery <- function(fit, ids, traits) {
  for (labels in list(ids, traits)) {
    if (!length(labels) || anyNA(labels) || any(!nzchar(labels)) ||
        anyDuplicated(labels)) {
      stop("Expected unique, nonmissing IDs and trait names.")
    }
  }
  result <- fit$result
  if (!identical(fit$spec$target, "multivariate_repeatability") ||
      !identical(result$diagnostics$target, "multivariate_repeatability_reml")) {
    stop("Expected the multivariate_repeatability REML fit.")
  }
  if (!isTRUE(result$converged)) stop("Repeatability fit did not converge.")
  if (!is.numeric(result$loglik) || length(result$loglik) != 1L ||
      !is.finite(result$loglik)) {
    stop("Expected a finite REML log likelihood.")
  }

  # Require exactly one finite value per key. Match within each trait so
  # punctuation in an ID cannot collide with a trait separator.
  table_matrix <- function(tab, key, levels, value, label) {
    if (!is.numeric(tab[[value]]) || any(!is.finite(tab[[value]])) ||
        nrow(tab) != length(levels) * length(traits) ||
        !setequal(tab$trait, traits)) {
      stop("Invalid ", label, " estimates or traits.")
    }
    out <- matrix(NA_real_, length(levels), length(traits),
                  dimnames = list(levels, traits))
    for (tr in traits) {
      rows <- tab[tab$trait == tr, , drop = FALSE]
      index <- match(levels, rows[[key]])
      if (anyNA(index) || nrow(rows) != length(levels)) {
        stop("Missing or duplicate ", label, " rows for ", tr, ".")
      }
      out[, tr] <- rows[[value]][index]
    }
    out
  }
  vc <- table_matrix(
    hsquared::variance_components(fit), "component",
    c("animal", "permanent", "residual"), "estimate", "variance_components"
  )
  covariance <- function(x, correlation, component) {
    if (!is.matrix(x) || !is.numeric(x) || any(!is.finite(x)) ||
        !identical(dimnames(x), list(traits, traits)) || !isSymmetric(x)) {
      stop("Invalid ", component, " covariance or trait labels.")
    }
    # A singular genetic or permanent term is possible. The residual must
    # be positive definite for the complete repeated records in this study.
    eigen_min <- min(eigen(x, symmetric = TRUE, only.values = TRUE)$values)
    if (any(diag(x) < 0) || eigen_min < -1e-12 * max(abs(x)) ||
        (component == "residual" && eigen_min <= 0)) {
      stop("Invalid ", component, " covariance eigenvalues.")
    }
    if (!isTRUE(all.equal(diag(x), vc[component, ], tolerance = 1e-12))) {
      stop("variance_components disagrees with ", component, " covariance.")
    }
    # Correlations involving a zero variance are undefined.
    if (all(diag(x) > 0) && !isTRUE(all.equal(
      correlation, stats::cov2cor(x), tolerance = 1e-12
    ))) {
      stop(component, " correlation disagrees with its covariance.")
    }
    x
  }
  G0 <- covariance(
    hsquared::genetic_covariance(fit), hsquared::genetic_correlation(fit), "animal"
  )
  P0 <- covariance(result$permanent_covariance, result$permanent_correlation, "permanent")
  R0 <- covariance(
    hsquared::residual_covariance(fit), hsquared::residual_correlation(fit), "residual"
  )
  total <- diag(G0 + P0 + R0)
  ratio <- function(tab, expected, label) {
    estimate <- tab$estimate[match(traits, tab$trait)]
    if (nrow(tab) != length(traits) || !is.numeric(estimate) ||
        any(!is.finite(estimate)) || any(abs(estimate - expected) > 1e-12)) {
      stop(label, " disagrees with the fitted covariance matrices.")
    }
    stats::setNames(estimate, traits)
  }
  list(
    G0 = G0, P0 = P0, R0 = R0,
    h2 = ratio(hsquared::heritability(fit), diag(G0) / total, "heritability"),
    repeatability = ratio(
      hsquared::repeatability(fit), diag(G0 + P0) / total, "repeatability"
    ),
    beta = table_matrix(
      hsquared::fixef(fit), "term", "(Intercept)", "estimate", "fixef"
    ),
    ebv = table_matrix(
      hsquared::breeding_values(fit), "id", ids, "value", "breeding_values"
    ),
    pe = table_matrix(
      hsquared::permanent_effects(fit), "id", ids, "value", "permanent_effects"
    ),
    loglik = result$loglik
  )
}
