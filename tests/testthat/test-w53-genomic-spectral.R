# A small, non-exchangeable VanRaden kernel with an interior REML optimum.
w53_panel <- function() {
  withr::local_seed(104)
  n <- 48L
  ids <- sprintf("g%02d", seq_len(n))
  M <- matrix(stats::rbinom(n * 75, 2, 0.35), n,
              dimnames = list(ids, paste0("s", 1:75)))
  p <- colMeans(M) / 2
  G <- tcrossprod(scale(M, scale = FALSE)) / sum(2 * p * (1 - p))
  K <- G + diag(0.01, n)
  x <- rep(0:1, n / 2)
  y <- 2 + 0.4 * x + drop(t(chol(K + diag(n))) %*% stats::rnorm(n))
  list(data = data.frame(id = ids, x = x, y = y), M = M, K = K, Q = solve(K))
}

w53_control <- function(se = "ai", ...) {
  hs_control(engine = "julia", se_method = se,
             engine_control = list(target = "genomic", ...))
}

test_that("only the default genomic optimizer with identity incidence enters the trial", {
  panel <- w53_panel()
  Q <- panel$Q
  spec <- hs_build_model_spec(
    y ~ x + genomic(1 | id, Ginv = Q), panel$data, stats::gaussian(), TRUE
  )
  payload <- hs_build_bridge_payload(spec)
  eligible <- function(z = payload$Z, control = w53_control()) {
    payload$Z <- z
    hs_spectral_eligible(payload, control)
  }
  expect_true(eligible())
  expect_true(eligible(control = w53_control("observed")))
  expect_false(eligible(payload$Z[c(2, 1, 3:48), ]))
  expect_false(eligible(payload$Z[c(1, 1, 3:48), ]))
  expect_false(eligible(payload$Z[-1, ]))
  expect_false(eligible(2 * payload$Z))
  expect_false(eligible(control = w53_control(iterations = 1L)))
  expect_false(eligible(control = w53_control(initial = c(sigma_a2 = 1, sigma_e2 = 2))))
  expect_false(eligible(control = hs_control()))
  payload$relationship <- "single_step"
  expect_false(eligible())
  payload$relationship <- "genomic"
  payload$method <- "ML"
  expect_false(eligible())
  payload$method <- "REML"
  payload$y <- numeric(2001)
  expect_false(eligible(Matrix::Diagonal(2001)))
})

test_that("a marker ridge only shifts independent residuals for distinct animals", {
  panel <- w53_panel()
  M <- panel$M
  dat <- panel$data
  for (idx in list(1:48, c(1, 1:48))) {
    spec <- hs_build_model_spec(
      y ~ x + genomic(1 | id, markers = M), dat[idx, ], stats::gaussian(), TRUE
    )
    pl <- hs_build_bridge_payload(spec)
    Z <- as.matrix(pl$Z)
    I <- diag(nrow(Z))
    G <- panel$K - diag(pl$ridge, ncol(Z))
    marginal <- function(kernel, e) 2 * Z %*% kernel %*% t(Z) + e * I
    gap <- marginal(panel$K, 1 - 2 * pl$ridge) - marginal(G, 1)
    expect_equal(gap, 2 * pl$ridge * (tcrossprod(Z) - I), tolerance = 1e-12)
    expect_equal(gap[1, 2], if (anyDuplicated(idx)) 0.02 else 0)
    expect_identical(hs_spectral_eligible(pl, w53_control()), !anyDuplicated(idx))
  }
})

# Independent REML in orthogonal error contrasts. Diagonalize the projected
# covariance, leaving n - p independent normal variates with variance a*d + e.
w53_contrasts <- function(panel, se) {
  X <- stats::model.matrix(~ x, panel$data)
  U <- qr.Q(qr(X), complete = TRUE)[, -seq_len(ncol(X))]
  eig <- eigen(crossprod(U, panel$K %*% U), symmetric = TRUE)
  D <- cbind(eig$values, 1)
  z <- drop(crossprod(U %*% eig$vectors, panel$data$y))
  variance <- function(r) {
    v <- drop(D %*% c(r, 1 - r))
    mean(z^2 / v) * c(r, 1 - r)
  }
  objective <- function(r) {
    v <- drop(D %*% variance(r))
    sum(log(2 * pi * v) + z^2 / v) / 2
  }
  opt <- stats::optimize(objective, c(0, 1), tol = 1e-10)
  theta <- variance(opt$minimum)
  v <- drop(D %*% theta)
  ai <- crossprod(D * (z / v^(3 / 2))) / 2
  info <- if (se == "ai") ai else 2 * ai - crossprod(D / v) / 2
  C <- solve(info)
  grad <- c(theta[2], -theta[1]) / sum(theta)^2
  list(
    theta = theta, se = sqrt(diag(C)),
    ratio_se = sqrt(drop(crossprod(grad, C %*% grad))),
    loglik = -opt$objective - as.numeric(determinant(crossprod(X))$modulus) / 2
  )
}

test_that("spectral and bridge fits agree for both kernels and SE methods", {
  hs_require_bridge("genomic spectral study")
  panel <- w53_panel()
  M <- panel$M
  Q <- panel$Q
  for (formula in list(y ~ x + genomic(1 | id, markers = M),
                       y ~ x + genomic(1 | id, Ginv = Q))) {
    for (se in c("ai", "observed")) {
      pair <- hs_genomic_spectral_study(formula, panel$data, w53_control(se))
      expect_identical(pair$status, "matched")
      fit <- pair$spectral
      ref <- pair$reference
      expect_s3_class(fit, "hsquared_fit")
      contrast <- w53_contrasts(panel, se)
      expect_equal(variance_components(fit)$estimate, contrast$theta, tolerance = 1e-5)
      expect_equal(as.numeric(logLik(fit)), contrast$loglik, tolerance = 1e-8)
      expect_equal(variance_component_standard_errors(fit)$se, contrast$se,
                   tolerance = 1e-4)
      expect_equal(heritability_standard_error(fit)$se, contrast$ratio_se,
                   tolerance = 1e-4)
      expect_identical(fit$result$diagnostics$optimizer_status, "spectral_converged")
      expect_identical(fit$result$se_method, se)
      expect_identical(fit$result$relationship_provenance, ref$result$relationship_provenance)
      expect_identical(fit$result$genomic_boundary$status, "interior")
      expect_identical(fit$result$converged, ref$result$converged)
      expect_identical(heritability(fit)$component, "genomic_variance_ratio")
      expect_equal(as.numeric(logLik(fit)), as.numeric(logLik(ref)), tolerance = 1e-8)
      expect_equal(variance_components(fit), variance_components(ref), tolerance = 1e-5)
      expect_equal(fixef(fit), fixef(ref), tolerance = 1e-5)
      expect_equal(breeding_values(fit), breeding_values(ref), tolerance = 1e-5)
      expect_equal(predict(fit), predict(ref), tolerance = 1e-5)
      expect_equal(prediction_error_variance(fit), prediction_error_variance(ref),
                   tolerance = 1e-5)
      expect_equal(reliability(fit), reliability(ref), tolerance = 1e-5)
      expect_equal(variance_component_standard_errors(fit),
                   variance_component_standard_errors(ref), tolerance = 1e-4)
      expect_equal(heritability_standard_error(fit), heritability_standard_error(ref),
                   tolerance = 1e-4)
      expect_equal(heritability_interval(fit), heritability_interval(ref), tolerance = 1e-4)
    }
  }
})

test_that("the study preserves both endpoints and AI rescue without substituting a fit", {
  hs_require_bridge("genomic spectral fallback")
  panel <- w53_panel()
  Q <- panel$Q
  dat <- panel$data
  limited <- hs_genomic_spectral_study(
    y ~ x + genomic(1 | id, Ginv = Q), dat, w53_control(iterations = 1L)
  )
  expect_identical(limited$reference$result$genomic_boundary$status, "interior_rescued")
  expect_identical(limited$status, "interior_rescued")
  expect_null(limited$spectral)
  expect_true(is.na(limited$seconds["spectral"]))

  # Concentrate signal at opposite ends of the nonconstant eigenspectrum.
  # The smallest eigenvalue belongs to the intercept, so omit it.
  U <- eigen(panel$K, symmetric = TRUE)$vectors
  for (upper in c(FALSE, TRUE)) {
    dat$y <- if (upper) 10 * U[, 1] + U[, 2] else 10 * U[, 47] + U[, 46]
    pair <- hs_genomic_spectral_study(y ~ genomic(1 | id, Ginv = Q), dat, w53_control())
    expect_identical(pair$status, if (upper) "boundary_upper" else "boundary_lower")
    expect_warning(ratio <- heritability(pair$reference), "variance-component boundary")
    expect_equal(ratio$estimate, as.numeric(upper))
    expect_null(pair$reference$result$variance_component_se)
    expect_null(pair$reference$result[["breeding_values"]])
    expect_null(pair$spectral)
    expect_true(is.na(pair$seconds["spectral"]))
  }
})

test_that("the study detects individual corrupted outputs and metadata", {
  hs_require_bridge("genomic spectral comparison")
  panel <- w53_panel()
  M <- panel$M
  pair <- hs_genomic_spectral_study(
    y ~ x + genomic(1 | id, markers = M), panel$data, w53_control()
  )
  reference <- pair$reference
  fitted <- pair$spectral
  expect_identical(fitted$payload, reference$payload)
  expect_identical(names(fitted$result), names(reference$result))
  expect_identical(hs_spectral_mismatches(reference, fitted), character())
  bad <- fitted
  bad$result$predictions$.fitted[1] <- bad$result$predictions$.fitted[1] + 0.01
  bad$result$breeding_values$id <- rev(bad$result$breeding_values$id)
  bad$result$heritability_se <- NA_real_
  bad$result$variance_component_se <- NULL
  bad$result$converged <- FALSE
  bad$result$relationship_provenance$ridge <- 0
  expect_setequal(
    hs_spectral_mismatches(reference, bad),
    c("predictions", "breeding_values", "heritability_se", "variance_component_se",
      "converged", "relationship_provenance")
  )
})

test_that("parity checks fail closed for missing, misaligned or non-spectral results", {
  x <- list(
    payload = list(ids = letters[1:3]),
    result = list(
      nobs = 3L, loglik = -2, se_method = "ai", heritability_se = 0.1,
      diagnostics = list(optimizer_status = "converged", iterations = 8L,
                         variance_components = "estimated_genomic_ai_reml"),
      genomic_boundary = list(status = "interior", reason = "ai_interior"),
      predictions = data.frame(.fitted = c(0, 1, 2))
    )
  )
  expect_true("diagnostics" %in% hs_spectral_mismatches(x, x))
  y <- x
  y$result$diagnostics$optimizer_status <- "spectral_converged"
  y$result$diagnostics$variance_components <- "estimated_genomic_spectral_reml"
  y$result$genomic_boundary$reason <- "spectral_interior"
  expect_identical(hs_spectral_mismatches(x, y), character())
  y$result$loglik <- -2.001
  y$result$se_method <- "observed"
  y$result$predictions <- matrix(0:2, ncol = 1)
  y$payload$ids <- rev(y$payload$ids)
  x$result["extra"] <- list(NULL)
  y$result$genomic_boundary$status <- "boundary_lower"
  y$result$heritability_se <- x$result$heritability_se <- NaN
  expect_setequal(
    hs_spectral_mismatches(x, y),
    c("payload", "loglik", "se_method", "genomic_boundary", "predictions", "extra",
      "heritability_se")
  )
})
