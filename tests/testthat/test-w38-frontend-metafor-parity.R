w38_ped <- data.frame(
  id = letters[1:4],
  sire = c(NA, NA, "a", "a"),
  dam = c(NA, NA, "b", "b")
)
w38_dat <- data.frame(y = c(1.2, 0.8, 2.1, 1.9), id = letters[1:4])
w38_formula <- y ~ animal(1 | id, pedigree = w38_ped)

test_that("method selects REML without changing existing calls", {
  ctl <- hs_control(engine = "validate")
  default <- hsquared(w38_formula, w38_dat, control = ctl)
  expect_identical(default$method, "REML")
  expect_identical(
    hsquared(w38_formula, w38_dat, method = NULL, control = ctl),
    default
  )
  expect_identical(
    hsquared(w38_formula, w38_dat, stats::gaussian(), TRUE, ctl),
    default
  )
  for (method in list("REML", "reml", " ReMl ", c(choice = "REML"))) {
    expect_identical(
      hsquared(w38_formula, w38_dat, method = method, control = ctl),
      default
    )
  }
  expect_identical(
    hsquared(w38_formula, w38_dat, REML = TRUE, method = "reml", control = ctl),
    default
  )
})

test_that("ML reaches supplied-variance routes and retains estimation limits", {
  testthat::local_mocked_bindings(
    hs_fit_julia_henderson_mme_payload = function(payload, ...) payload$method,
    .package = "hsquared"
  )
  ctl <- hs_control(
    engine = "julia",
    engine_control = list(
      target = "henderson_mme",
      variance_components = c(sigma_a2 = 1, sigma_e2 = 1)
    )
  )
  for (method in c("ML", "ml", " Ml ")) {
    expect_identical(
      hsquared(w38_formula, w38_dat, method = method, control = ctl),
      "ML"
    )
  }
  expect_identical(
    hsquared(w38_formula, w38_dat, REML = FALSE, method = "ML", control = ctl),
    hsquared(w38_formula, w38_dat, REML = FALSE, control = ctl)
  )
  for (engine in c("fit", "validate")) {
    expect_error(
      hsquared(w38_formula, w38_dat, method = "ml", control = hs_control(engine)),
      "ML estimation", class = "hsquared_unsupported_syntax"
    )
  }
})

test_that("invalid or conflicting estimation arguments fail before dispatch", {
  invalid <- list(
    "", "RE", "DL", NA_character_, character(), c("REML", "ML"),
    1, TRUE, factor("ML"), list("ML"), matrix("ML"), hs_control()
  )
  for (bad in invalid) {
    expect_error(hsquared(w38_formula, w38_dat, method = bad), "method.*REML.*ML")
  }
  expect_error(
    hsquared(w38_formula, w38_dat, REML = TRUE, method = "ml"),
    "conflict.*REML.*method"
  )
  expect_error(
    hsquared(w38_formula, w38_dat, REML = FALSE, method = "REML"),
    "conflict.*REML.*method"
  )
  expect_error(hsquared(w38_formula, w38_dat, REML = NA, method = "ML"), "REML")
})

w38_fit <- function() {
  hsquared:::hs_new_fit(
    spec = list(method = "REML", family = list(family = "gaussian")),
    payload = list(y = seq_len(12)),
    result = list(
      converged = TRUE,
      loglik = -12.5,
      df = 4L,
      nobs = 12L,
      variance_components = data.frame(
        component = c("residual", "animal"), estimate = c(2.25, 1)
      )
    )
  )
}

test_that("summary reports scalar fit statistics and keeps existing fields", {
  fit <- w38_fit()
  s <- summary(fit)
  expect_s3_class(s, "summary_hsquared_fit")
  expect_identical(s$variance_components, fit$result$variance_components)
  expect_identical(s$method, "REML")
  expect_identical(s$logLik, -12.5)
  expect_identical(s$AIC, 33)
  expect_equal(s$BIC, 25 + log(12) * 4)
  expect_identical(s$deviance, 25)
  expect_identical(s$nobs, 12L)
  expect_equal(s$df, 4L)
  expect_identical(s$df.residual, 8L)
  expect_identical(s$sigma, 1.5)
  out <- capture.output(printed <- print(s))
  expect_identical(printed, s)
  expect_true(any(grepl("logLik.*-12.5.*AIC.*33.*BIC.*deviance.*25", out)))

  fit$spec <- list(REML = FALSE)
  expect_identical(summary(fit)$method, "ML")
  fit$result$diagnostics <- list(method = "REML")
  expect_identical(summary(fit)$method, "REML")
  fit$spec$REML <- TRUE
  fit$result$diagnostics$method <- "ML"
  expect_identical(summary(fit)$method, "ML")
  fit$result$diagnostics <- NULL
  expect_identical(summary(fit)$method, "REML")
  fit$spec <- list(method = "SNP-BLUP-REML")
  expect_identical(summary(fit)$method, "REML")
})

test_that("unavailable likelihoods do not obscure convergence or counts", {
  fit <- w38_fit()
  fit$result$converged <- FALSE
  fit$result$nobs <- NULL
  s <- summary(fit)
  for (field in c("logLik", "AIC", "BIC", "deviance")) {
    expect_identical(s[[field]], NA_real_)
  }
  expect_identical(s$nobs, 12L)
  expect_identical(s$df.residual, 8L)
  expect_identical(s$sigma, 1.5)
  out <- paste(capture.output(print(s)), collapse = "\n")
  expect_match(out, "converged: FALSE")
  expect_no_match(out, "logLik|AIC|BIC|deviance")

  fit$result$converged <- TRUE
  fit$result$diagnostics <- list(loglik_comparable_across_routes = FALSE)
  s <- summary(fit)
  expect_identical(s$AIC, NA_real_)
  expect_equal(s$BIC, 25 + log(12) * 4)
  expect_no_match(paste(capture.output(print(s)), collapse = "\n"), "AIC|NA")
})

test_that("a multivariate summary has no single residual standard deviation", {
  fit <- w38_fit()
  fit$spec$target <- "multivariate"
  fit$payload <- list(Y = matrix(seq_len(12), ncol = 2))
  s <- summary(fit)
  expect_identical(s$sigma, NA_real_)
  expect_identical(s$nobs, 12L)
  expect_identical(s$df.residual, 8L)
  expect_equal(s$BIC, 25 + log(12) * 4)
  expect_output(print(s), "logLik.*AIC.*BIC.*deviance")
})

test_that("sigma requires one finite nonnegative Gaussian residual variance", {
  fit <- w38_fit()
  for (ve in c(NA_real_, Inf, -1, 0)) {
    fit$result$variance_components$estimate[1] <- ve
    expect_identical(summary(fit)$sigma, if (isTRUE(ve == 0)) 0 else NA_real_)
  }
  fit$spec$family <- list(family = "poisson")
  fit$spec$method <- "laplace"
  expect_identical(summary(fit)$sigma, NA_real_)
  expect_identical(summary(fit)$method, "laplace")
  fit <- w38_fit()
  fit$result$variance_components$component[] <- "residual"
  expect_identical(summary(fit)$sigma, NA_real_)
  fit$result$variance_components <- NULL
  fit$result$residual_variance <- 4
  expect_identical(summary(fit)$sigma, 2)
})

test_that("missing metadata and nonfinite values return typed scalar NAs", {
  fit <- hsquared:::hs_new_fit(spec = list(), payload = list(), result = list())
  s <- summary(fit)
  expect_identical(s$nobs, NA_integer_)
  expect_identical(s$df.residual, NA_integer_)
  for (field in c("df", "logLik", "AIC", "BIC", "deviance", "sigma")) {
    expect_identical(s[[field]], NA_real_)
  }
  expect_no_match(paste(capture.output(print(s)), collapse = "\n"), "logLik|AIC|BIC")
  fit$result <- list(loglik = -Inf, nobs = 0L, df = 3L)
  expect_identical(summary(fit)$deviance, NA_real_)
  fit$result$loglik <- -12
  expect_identical(summary(fit)$BIC, NA_real_)
  fit$result$nobs <- 12L
  fit$result$df <- NA_real_
  s <- summary(fit)
  expect_identical(s$deviance, 24)
  expect_identical(s$BIC, NA_real_)
  expect_identical(s$df.residual, NA_integer_)
})
