w38_fit <- function() {
  hsquared:::hs_new_fit(
    spec = list(
      formula = y ~ age + animal(1 | id, pedigree = ped),
      family = list(family = "gaussian", link = "identity"),
      target = "animal"
    ),
    payload = list(
      y = 1:10,
      X = cbind("(Intercept)" = 1, age = 11:20)
    ),
    result = list(
      converged = TRUE,
      loglik = -12.5,
      df = 4L,
      nobs = 10L,
      marginal_method = "exact",
      diagnostics = list(
        method = "REML",
        loglik_convention = "full",
        loglik_comparable_across_routes = TRUE
      ),
      variance_components = data.frame(
        component = c("residual", "animal"),
        estimate = c(2.25, 0.25)
      )
    )
  )
}

test_that("BIC uses the likelihood df and each fit's observation count", {
  a <- w38_fit()
  b <- a
  b$result$loglik <- -11
  b$result$df <- 5L
  b$result$nobs <- NULL # nobs() falls back to the response length
  expect_identical(stats::BIC(a), 25 + log(10) * 4)
  expect_identical(stats::BIC(b), stats::BIC(stats::logLik(b)))
  expect_identical(
    stats::BIC(a, second = b),
    data.frame(
      df = c(4, 5), BIC = c(25, 22) + log(10) * c(4, 5),
      row.names = c("model1", "model2")
    )
  )
  expect_identical(stats::AIC(a, b, k = 3)$AIC, c(37, 37))
  expect_identical(stats::AIC(a, k = 3), 37)
  b$result$nobs <- 9L
  expect_identical(stats::BIC(a, b)$BIC[2], 22 + log(9) * 5)
})

test_that("BIC and AIC enforce the same comparison contract", {
  a <- w38_fit()
  changes <- list(
    list(c("result", "diagnostics", "method"), "ML"),
    list(c("result", "marginal_method"), "laplace"),
    list(c("result", "diagnostics", "loglik_convention"), "other"),
    list(c("spec", "family", "family"), "poisson"),
    list(c("payload", "y"), 10:1),
    list(c("payload", "X"), a$payload$X[, 1, drop = FALSE])
  )
  for (change in changes) {
    b <- a
    b[[change[[1]]]] <- change[[2]]
    expect_error(stats::BIC(a, b), "BIC comparison requires matching data")
    expect_error(stats::AIC(a, b), "AIC comparison requires matching data")
  }
  expect_error(stats::BIC(a, list()), "BIC comparison.*hsquared_fit")
  b <- a
  b$result$diagnostics$loglik_comparable_across_routes <- FALSE
  expect_error(stats::BIC(b), "BIC is unavailable")
  expect_error(stats::BIC(a, b), "not comparable across routes")
  expect_identical(stats::deviance(b), 25)
})

test_that("deviance and residual df use logLik and handle unknown df", {
  fit <- w38_fit()
  expect_identical(stats::deviance(fit), 25)
  expect_identical(stats::df.residual(fit), 6L)
  for (df in list(NULL, NA_integer_, NaN, Inf, -Inf)) {
    fit$result$df <- df
    expect_identical(stats::df.residual(fit), NA_integer_)
  }
})

test_that("likelihood extractors inherit logLik refusals for any fit", {
  a <- w38_fit()
  failed <- stochastic <- gllvm <- a
  failed$result$converged <- FALSE
  stochastic$result$diagnostics$loglik_stochastic <- TRUE
  gllvm$spec$target <- "genetic_gllvm"
  for (b in list(failed, stochastic, gllvm)) {
    msg <- tryCatch(stats::logLik(b), error = conditionMessage)
    expect_error(stats::BIC(b), msg, fixed = TRUE)
    expect_error(stats::BIC(a, b), msg, fixed = TRUE)
    expect_error(stats::deviance(b), msg, fixed = TRUE)
    expect_error(stats::df.residual(b), msg, fixed = TRUE)
  }
  expect_error(stats::sigma(failed), "converge")
  expect_warning(VarCorr(failed), "converge")
})

test_that("sigma extracts a single valid Gaussian residual variance", {
  fit <- w38_fit()
  expect_identical(stats::sigma(fit), 1.5)
  fit$result$variance_components$estimate[1] <- 0
  expect_warning(sd_zero <- stats::sigma(fit), "boundary")
  expect_identical(sd_zero, 0)
  for (value in c(-1, NA_real_, Inf)) {
    fit$result$variance_components$estimate[1] <- value
    expect_error(stats::sigma(fit), "residual variance")
  }
  fit$result$variance_components <- fit$result$variance_components[2, ]
  expect_error(stats::sigma(fit), "residual variance")
  fit$result$variance_components <- NULL
  expect_error(stats::sigma(fit), "residual variance")
  fit <- w38_fit()
  fit$result$variance_components$component[] <- "residual"
  expect_error(stats::sigma(fit), "residual variance")
  fit <- w38_fit()
  fit$result$diagnostics$optimizer_status <- "not_converged"
  expect_error(stats::sigma(fit), "converged fit")
  fit <- w38_fit()
  fit$spec$family <- list(family = "poisson", link = "log")
  expect_error(stats::sigma(fit), "Gaussian")
})

test_that("formula and model.matrix preserve the stored model and design", {
  fit <- w38_fit()
  expect_identical(stats::formula(fit), fit$spec$formula)
  expect_identical(stats::model.matrix(fit), fit$payload$X)
  fit$spec$formula <- "y ~ age"
  expect_s3_class(stats::formula(fit), "formula")
  expect_identical(all.vars(stats::formula(fit)), c("y", "age"))
  fit$spec$formula <- NULL
  expect_error(stats::formula(fit), "did not retain the model formula")
  fit$call <- quote(hsquared(data = dat, formula = y ~ age))
  expect_identical(all.vars(stats::formula(fit)), c("y", "age"))
  fit$call <- quote(hsquared(f, data = dat))
  expect_error(stats::formula(fit), "did not retain the model formula")
  fit$payload$X <- NULL
  expect_error(stats::model.matrix(fit), "fixed-effect design matrix")
})

test_that("VarCorr returns a printable variance table with nonnegative SDs", {
  fit <- w38_fit()
  tab <- VarCorr(fit)
  expect_identical(class(tab), c("hs_varcorr", "data.frame"))
  expect_identical(tab$component, c("residual", "animal"))
  expect_identical(tab$variance, c(2.25, 0.25))
  expect_identical(tab$sd, c(1.5, 0.5))
  expect_output(out <- withVisible(print(tab, digits = 3)), "residual")
  expect_false(out$visible)
  expect_identical(out$value, tab)
  fit$result$variance_components <- data.frame(
    component = c("direct", "maternal", "covariance", "residual"),
    estimate = c(0.5, -1e-15, -0.01, 1)
  )
  tab <- VarCorr(fit)
  expect_identical(tab$component, c("direct", "maternal", "residual"))
  expect_identical(tab$variance, c(0.5, -1e-15, 1))
  expect_identical(tab$sd, c(sqrt(0.5), 0, 1))
})

test_that("multivariate fits retain trait labels and compare the whole Y", {
  a <- w38_fit()
  a$spec$target <- "multivariate"
  a$payload$y <- NULL
  a$payload$Y <- cbind(height = 1:10, mass = 11:20)
  a$result$variance_components <- data.frame(
    component = rep(c("genetic", "residual"), each = 2),
    trait = rep(c("height", "mass"), 2),
    estimate = c(1, 4, 9, 16)
  )
  expect_error(stats::sigma(a), "multivariate")
  expect_identical(VarCorr(a)$trait, variance_components(a)$trait)
  expect_identical(VarCorr(a)$sd, c(1, 2, 3, 4))
  expect_identical(stats::BIC(a, a)$BIC, rep(stats::BIC(a), 2))
  b <- a
  b$payload$Y[1, 2] <- 0L
  expect_error(stats::BIC(a, b), "matching data")
  a$spec$target <- "genetic_gllvm"
  a$result$variance_components <- data.frame(
    component = "genetic", trait = c("height", "mass"),
    estimate = c(1, 4), scale = "link"
  )
  expect_identical(VarCorr(a)$scale, c("link", "link"))
  expect_error(stats::sigma(a), "multivariate")
})

test_that("the four unsupported inference methods still refuse fits", {
  fit <- w38_fit()
  expect_error(stats::confint(fit), "Validated confidence intervals")
  expect_error(stats::vcov(fit), "validated estimator variance-covariance")
  expect_error(stats::profile(fit), "Profile-likelihood intervals")
  expect_error(stats::anova(fit), "Likelihood-ratio / ANOVA comparison")
})
