# Issue 299. Keep the scale checks independent of the optional milk data.
rr299_fixture <- function() {
  ped <- data.frame(id = paste0("cow", 1:12), sire = NA_character_, dam = NA_character_)
  dim <- c(100, 200, 400, 600, 800)
  d <- expand.grid(id = ped$id, dim = dim, stringsAsFactors = FALSE)
  cow <- match(d$id, ped$id)
  d$group <- cow %% 2
  t <- (d$dim - 450) / 350
  a <- sin(cow * 2.3)
  b <- cos(cow * 1.7) - 0.5 * a
  d$y <- 5 + 0.3 * d$group + a + b * t + 0.4 * sin(seq_len(nrow(d)) * 3.7)
  list(data = d, ped = ped)
}

# Relative to the largest entry, so a near-zero BLUP need not agree in
# relative error. Compare after returning to common units, including tiny y.
rr299_equal <- function(x, ref) {
  expect_identical(dim(x), dim(ref))
  expect_identical(length(x), length(ref))
  expect_lte(max(abs(x - ref)), 256 * .Machine$double.eps * max(abs(ref)))
}

test_that("RR dispatch preserves the original response, design and DIM bounds", {
  fx <- rr299_fixture()
  d <- fx$data
  d$y <- 4800 * d$y
  spec <- hsquared:::hs_build_model_spec(
    y ~ group + animal(rr(dim, order = 2) | id, pedigree = fx$ped),
    data = d, family = stats::gaussian(), REML = TRUE
  )
  payload <- hsquared:::hs_build_bridge_payload(spec)
  input <- hsquared:::hs_rr_dispatch_response(payload)
  expect_identical(payload$y, d$y)
  expect_identical(input$scale, stats::sd(d$y))
  expect_identical(input$y, d$y / input$scale)
  rr299_equal(input$y * input$scale, payload$y)
  expect_identical(payload$random_regression$values, d$dim)
  rr <- payload$random_regression
  expect_equal(c(rr$lower, rr$upper), range(d$dim))
  expect_warning(hsquared:::hs_warn_rr_response_scale(spec), "automatically")
  for (y in list(1, rep(3, 4), c(NA_real_, 1), c(Inf, 2))) {
    expect_identical(hsquared:::hs_rr_response_scale(y), 1)
  }
})

test_that("RR restores the units of estimates and any matching SEs exactly once", {
  # Optional fields exercise the conversion only. The current Julia RR fit
  # estimates neither permanent environment nor standard errors.
  raw <- list(
    K_g = matrix(c(2, -0.3, -0.3, 1), 2), K_pe = diag(c(1, 0.5)),
    sigma_e2 = 0.8, beta = c(5, 0.3), coef_values = matrix(1:6, 3),
    K_g_se = diag(2), K_pe_se = diag(2), sigma_e2_se = 0.1,
    beta_se = c(0.2, 0.1), coef_values_se = matrix(0.2, 3, 2),
    loglik = -7.25, iterations = 29L, converged = FALSE
  )
  for (s in c(1e-3, 1, 4800, 1e4)) {
    out <- hsquared:::hs_rr_restore_units(raw, s, 13L)
    for (key in c("K_g", "K_pe", "sigma_e2", "K_g_se", "K_pe_se", "sigma_e2_se")) {
      expect_equal(out[[key]], raw[[key]] * s^2, tolerance = 0)
    }
    for (key in c("beta", "coef_values", "beta_se", "coef_values_se")) {
      expect_equal(out[[key]], raw[[key]] * s, tolerance = 0)
    }
    expect_identical(out$loglik, raw$loglik - 13 * log(s))
    expect_identical(out$iterations, raw$iterations)
    expect_false(out$converged)
  }
})

test_that("a cached correlation surface stays dimensionless", {
  surface <- matrix(c(1, -0.4, -0.4, 1), 2)
  raw <- list(rr_covariance_surface_plot_data = list(
    covariate = c(-1, 1), surface = surface, is_correlation = TRUE
  ))
  result <- list(random_regression = list(lower = 100, upper = 800))
  out <- hsquared:::hs_attach_random_regression_plot_data(result, raw, 4800^2)
  expect_identical(out$rr_covariance_surface_plot_data$surface, surface)
  expect_equal(out$rr_covariance_surface_plot_data$covariate, c(100, 800))
})

test_that("raw DIM and rescaled covariates give the same normalized Legendre basis", {
  t <- c(-1, -0.5, 0, 0.5, 1)
  phi <- cbind(rep(sqrt(1 / 2), 5), sqrt(3 / 2) * t, sqrt(5 / 2) * (3 * t^2 - 1) / 2)
  for (x in list(450 + 350 * t, 450000 + 350000 * t, t, 1e308 * t, 5e307 * (1 + t))) {
    z <- hsquared:::hs_standardize_covariate(x, min(x), max(x))
    rr299_equal(z, t)
    rr299_equal(hsquared:::hs_legendre_design(z, 3L), phi)
    rr299_equal(hsquared:::hs_unstandardize_covariate(z, min(x), max(x)), x)
  }
})

test_that("live RR estimates, DIM functions and REML diagnostics agree across units", {
  hs_require_bridge("RR response-scale parity (#299)")
  fx <- rr299_fixture()
  d <- fx$data
  ped <- fx$ped
  fit_at <- function(response, iterations = 2000L) {
    d$y <- response
    # This fixture deliberately uses repeated records with no permanent term.
    withCallingHandlers(
      hsquared(
        y ~ group + animal(rr(dim, order = 2) | id, pedigree = ped),
        data = d, family = stats::gaussian(), REML = TRUE,
        control = hs_control(
          engine = "julia",
          engine_control = list(target = "random_regression", iterations = iterations)
        )
      ),
      warning = function(w) {
        if (grepl("far from unit scale|repeated records per individual",
                  conditionMessage(w))) {
          invokeRestart("muffleWarning")
        }
      }
    )
  }
  ref <- fit_at(d$y)
  expect_true(ref$result$converged)
  expect_lt(rr_covariance(ref)[1, 2], -0.1)
  expect_error(variance_component_standard_errors(ref), "does not contain")
  expect_error(covariance_standard_errors(ref), "does not contain")
  expect_error(stats::vcov(ref), "not implemented")
  grid <- c(100, 150, 300, 450, 600, 750, 800)
  covariance <- function(dim) {
    phi <- cbind(1 / sqrt(2), sqrt(3 / 2) * (dim - 450) / 350)
    phi %*% rr_covariance(ref) %*% t(phi)
  }
  G <- covariance(grid)
  plot_G <- covariance(seq(100, 800, length.out = 25))
  df <- nrow(d) - 2L
  # Independent REML check in original units. These cows are unrelated,
  # so only records from the same cow share a genetic covariance.
  V <- covariance(d$dim) * outer(d$id, d$id, "==")
  diag(V) <- diag(V) + ref$result$residual_variance
  X <- cbind(1, d$group)
  XtViX <- crossprod(X, solve(V, X))
  residual <- d$y - X %*% fixef(ref)$estimate
  logdet <- function(x) 2 * sum(log(diag(chol(x))))
  ll <- -0.5 * (df * log(2 * pi) + logdet(V) + logdet(XtViX) +
    drop(crossprod(residual, solve(V, residual))))
  rr299_equal(as.numeric(stats::logLik(ref)), ll)
  s <- stats::sd(d$y)
  for (a in c(1e-3, 1 / s, 1000, 4800, 1e4)) {
    y <- if (a == 1 / s) d$y / s else a * d$y
    fit <- fit_at(y)
    r <- fit$result
    expect_true(r$converged)
    expect_identical(r$diagnostics$optimizer_status, "converged")
    expect_identical(r$diagnostics$iterations, ref$result$diagnostics$iterations)
    expect_identical(r$diagnostics$response_scale, stats::sd(y))
    expect_identical(fit$payload$y, y)
    expect_identical(fit$payload$X, ref$payload$X)
    expect_identical(fit$payload$Z, ref$payload$Z)
    expect_identical(fit$payload$random_regression, ref$payload$random_regression)
    rr299_equal(JuliaCall::julia_eval("hsq_y"), d$y / s)
    rr299_equal(
      JuliaCall::julia_eval("hsq_Phi"),
      hsquared:::hs_legendre_design((d$dim - 450) / 350, 2L)
    )
    rr299_equal(rr_covariance(fit) / a^2, rr_covariance(ref))
    rr299_equal(variance_components(fit)$estimate / a^2, variance_components(ref)$estimate)
    rr299_equal(r$residual_variance / a^2, ref$result$residual_variance)
    rr299_equal(fixef(fit)$estimate / a, fixef(ref)$estimate)
    rr299_equal(random_coefficients(fit)$value / a, random_coefficients(ref)$value)
    engine_ll <- as.numeric(JuliaCall::julia_eval("hsq_fit.loglik"))
    expect_identical(r$loglik, engine_ll - df * log(stats::sd(y)))
    rr299_equal(as.numeric(stats::logLik(fit)), as.numeric(stats::logLik(ref)) - df * log(a))
    rr299_equal(rr_genetic_variance(fit, at = grid)$value / a^2, diag(G))
    rr299_equal(rr_correlation(fit, at = grid), stats::cov2cor(G))
    rr299_equal(rr_heritability(fit, at = grid)$value, rr_heritability(ref, at = grid)$value)
    gv <- r$rr_genetic_variance_plot_data
    rr299_equal(gv$value, rr_genetic_variance(fit)$value)
    rr299_equal(gv$genetic_variance, gv$value)
    rr299_equal(gv$heritability, rr_heritability(fit)$value)
    rr299_equal(r$rr_covariance_surface_plot_data$surface / a^2, plot_G)
  }
  short <- fit_at(4800 * d$y, iterations = 1L)
  expect_false(short$result$converged)
  expect_identical(short$result$diagnostics$optimizer_status, "not_converged")
  expect_null(short$result$loglik)
  expect_null(short$result$df)
})
