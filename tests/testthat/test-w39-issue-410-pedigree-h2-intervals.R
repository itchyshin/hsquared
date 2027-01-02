test_that("the default still returns only the engine interval for inspection", {
  f <- hs_pedigree_h2_fixture()
  # Native fit_ai_reml -> heritability_interval on these 12 records,
  # HSquared.jl 19ffdc3, default average information. No Julia needed here.
  row <- hs_normalize_heritability_interval(list(
    heritability = 0.6789778406320203, lower = 0.015290814879483548,
    upper = 0.9965407930514164, level = 0.95,
    se = 0.5465034496452872, method = "delta"
  ))
  dense <- hs_pedigree_h2_intervals(f$y, f$X, f$A, .5, Z = matrix(f$y, 12))
  expect_equal(dense$fit$h2, row$estimate, tolerance = 1e-6)
  expect_equal(dense$wald$se, row$se, tolerance = 1e-6)
  expect_lt(max(abs(c(dense$wald$lower, dense$wald$upper) -
    c(row$lower, row$upper))), 1e-6)
  fit <- hs_new_fit(
    spec = list(method = "REML", target = "ai_reml", family = list(family = "gaussian")),
    payload = list(y = f$y),
    result = list(
      converged = TRUE, heritability_interval = row,
      variance_components = data.frame(
        component = c("animal", "residual"), estimate = c(dense$fit$va, dense$fit$ve)
      )
    )
  )
  expect_identical(heritability_interval(fit), row)
  expect_identical(summary(fit)$heritability_interval, row)
  expect_error(heritability_interval(fit, method = "profile"), "does not accept")
  expect_error(heritability_interval(fit, level = 0.9), "does not accept")
  expect_error(heritability_interval(fit, 1), "unnamed argument")
  expect_error(stats::confint(fit), "not implemented")
  fit$result$converged <- FALSE
  expect_warning(value <- heritability_interval(fit), "did not converge")
  expect_identical(value, row)
  expect_null(summary(fit)$heritability_interval)
  fit$result$converged <- TRUE
  fit$result$variance_components$estimate <- c(0, 1)
  expect_warning(value <- heritability_interval(fit), "not reportable")
  expect_identical(value, row)
  expect_null(summary(fit)$heritability_interval)
  fit$result$variance_components$estimate <- c(1, 1)
  fit$result$heritability_interval <- NULL
  expect_error(heritability_interval(fit), "experimental heritability")
})

test_that("profile differences match observation-space Cholesky REML", {
  f <- hs_pedigree_h2_fixture()
  expect_equal(f$X, stats::model.matrix(~ sex, f$data), ignore_attr = TRUE)
  expect_equal(f$X[, 2], rep(c(1, 0), 6))
  expect_equal(f$pedigree$sire, rep(c(NA, "1", "3"), each = 4))
  expect_equal(f$pedigree$dam, rep(c(NA, "2", "4"), each = 4))
  expect_equal(f$A[5, c(1, 2, 3, 5, 6, 9)], c(.5, .5, 0, 1, .5, 0))
  expect_equal(f$y, f$data$y)
  fit <- hs_pedigree_h2_profile(f$y, f$X, f$A)
  expect_identical(fit$status, "ok")
  expect_equal(fit$h2, 0.67898, tolerance = 1e-4)
  grid <- c(0, 0.5, fit$h2, 1)
  reference <- vapply(grid, function(h) {
    H <- h * f$A + (1 - h) * diag(12)
    W <- chol2inv(chol(H))
    beta <- solve(crossprod(f$X, W %*% f$X), crossprod(f$X, W %*% f$y))
    r <- f$y - f$X %*% beta
    total <- drop(crossprod(r, W %*% r)) / 10
    point <- hs_pedigree_h2_profile(f$y, f$X, f$A, h)
    expect_identical(point$status, "ok")
    expect_identical(point$h2, h)
    expect_equal(point$beta, as.numeric(beta), tolerance = 1e-9)
    expect_equal(point$total, total, tolerance = 1e-9)
    expect_equal(point$va, h * total)
    expect_equal(point$ve, (1 - h) * total)
    direct <- hs_gaussian_loglik_reference(
      f$y, f$X, diag(12), solve(f$A), h * total, (1 - h) * total
    )
    point$loglik - direct$loglik
  }, numeric(1))
  expect_lt(max(abs(reference - reference[3])), 1e-6)
  expect_lt(max(abs(reference)), 1e-6)
})

test_that("diagnostics distinguish singularity, no residual variation and confounding", {
  f <- hs_pedigree_h2_fixture()
  u <- hs_pedigree_h2_fixture(unrelated = TRUE)
  expect_identical(u$A, diag(12))
  expect_true(all(is.na(u$pedigree$sire) & is.na(u$pedigree$dam)))
  profile <- hs_pedigree_h2_profile
  expect_identical(profile(u$y, u$X, u$A)$status, "unidentified_ratio")
  expect_identical(profile(1e200 * f$y, f$X, f$A)$status, "numerical_failure")
  expect_identical(profile(f$y, f$X, diag(12) + 1, .5)$status, "unidentified_ratio")
  expect_identical(profile(drop(f$X %*% c(2, -.3)), f$X, f$A)$status, "zero_total_variance")
  expect_equal(profile(1e-7 * f$y, f$X, f$A)$h2, profile(f$y, f$X, f$A)$h2,
    tolerance = 1e-7)
  S <- f$A
  S[12, ] <- S[1, ]
  S[, 12] <- S[, 1]
  expect_identical(profile(f$y, f$X, S, 1)$status, "singular_covariance")
  expect_identical(profile(f$y, f$X, S, .5)$status, "ok")
  expect_identical(profile(f$y, f$X, S, 0)$status, "ok")
  expect_error(profile(f$y, f$X, f$A, 1.1), "h2")
  expect_error(profile(f$y, cbind(f$X, 1), f$A), "rank")
  expect_error(profile(f$y[-1], f$X, f$A), "length")
})

test_that("upper-tail ties, plus one and failed refits use all attempts", {
  tail <- hs_h2_tail(2, c(2 - 1e-9, 2, 3, 1), .05)
  expect_identical(tail$exceedances, 3L)
  expect_equal(tail$p_value, 4 / 5)
  bounds <- hs_h2_tail(2, c(1, NA, 0, Inf), .2)
  expect_identical(bounds$failures, 2L)
  expect_equal(c(bounds$p_lower, bounds$p_upper), c(.2, .6))
  expect_true(is.na(bounds$p_value))
  expect_identical(bounds$decision, "unresolved")
  expect_identical(hs_h2_tail(2, c(1, NA, 0, Inf), .6)$decision, "reject")
  expect_identical(hs_h2_tail(2, c(1, NA, 0, Inf), .1)$decision, "accept")
})

test_that("test inversion preserves gaps, isolated points and unresolved runs", {
  grid <- (0:8) / 8
  set <- hs_h2_invert(grid, c(
    "accept", "accept", "reject", "accept", "unresolved",
    "unresolved", "accept", "reject", "unresolved"
  ))
  expect_equal(set$components, data.frame(lower = c(0, 3, 6) / 8, upper = c(1, 3, 6) / 8))
  expect_equal(set$unresolved, data.frame(lower = c(4, 8) / 8, upper = c(5, 8) / 8))
  expect_equal(set$total_length, 1 / 8)
  expect_equal(nrow(hs_h2_invert(0, "reject")$components), 0)
  expect_error(hs_h2_invert(c(.5, .5), c("accept", "reject")), "increasing")
})

test_that("four methods use the fitted or candidate-specific response matrices", {
  f <- hs_pedigree_h2_fixture()
  grid <- (0:4) / 4
  set.seed(410)
  Z <- matrix(stats::rnorm(12 * 39), 12)
  out <- hs_pedigree_h2_intervals(f$y, f$X, f$A, grid, Z = Z)
  expect_identical(out$fit$status, "ok")
  for (method in list(out$wald, out$percentile)) {
    expect_identical(method$status, "ok")
    expect_true(0 <= method$lower && method$lower <= method$upper && method$upper <= 1)
  }
  expect_equal(out$profile$cutoff, stats::qchisq(c(.9, .95, .95, .95, .9), 1))
  expect_equal(out$profile$components, data.frame(lower = 0, upper = 1))
  # Independent Julia #523 likelihood ratios for the exact faces and midpoint.
  expect_equal(out$profile$statistic[c(1, 3, 5)],
    c(2.023023233690033, 0.1026422527722417, 0.7088016352574762),
    tolerance = 1e-6)
  expect_true(all(out$profile$statistic >= 0))
  expect_identical(out$calibrated$status, "ok")
  expect_true(nrow(out$calibrated$components) > 0)
  expect_equal(c(out$percentile$lower, out$percentile$upper),
    as.numeric(stats::quantile(out$percentile$estimates, c(.025, .975))))
  expected <- function(pt) {
    H <- pt$h2 * f$A + (1 - pt$h2) * diag(12)
    drop(f$X %*% pt$beta) + sqrt(pt$total) * t(chol(H)) %*% Z
  }
  expect_equal(out$percentile$Y_boot, expected(out$fit))
  for (i in seq_along(grid)) {
    test <- out$calibrated$tests[[i]]
    expect_equal(test$Y_boot, expected(test$null))
    expect_equal(test$null$h2, grid[i])
    expect_equal(test$failures, 0)
    expect_true(all(test$refits$retries == 0))
    expect_equal(test$refits$statistic,
      pmax(0, 2 * (test$refits$full_loglik - test$refits$null_loglik)))
  }
  Y <- lapply(out$calibrated$tests, function(test) test$Y_boot)
  replay <- hs_pedigree_h2_intervals(f$y, f$X, f$A, grid,
    Y_fitted = out$percentile$Y_boot, Y_null = Y)
  expect_identical(replay, out)
  first <- Y[[3]][, 1]
  null <- hs_pedigree_h2_profile(first, f$X, f$A, .5)
  fit <- hs_pedigree_h2_profile(first, f$X, f$A)
  trace <- replay$calibrated$tests[[3]]$refits
  expect_equal(trace$null_loglik[1], null$loglik)
  expect_equal(trace$full_loglik[1], fit$loglik)
  expect_equal(trace$h2[1], fit$h2)
})

test_that("failed columns remain visible and cannot supply percentile limits", {
  f <- hs_pedigree_h2_fixture()
  bad <- cbind(f$y, rep(NA_real_, 12), rep(1, 12), f$y)
  out <- hs_pedigree_h2_intervals(f$y, f$X, f$A, .5, level = .3,
    Y_fitted = bad, Y_null = list(bad))
  test <- out$calibrated$tests[[1]]
  expect_equal(test$B, 4)
  expect_equal(test$failures, 2)
  expect_equal(test$exceedances, 2)
  expect_equal(test$refits$status, c("ok", "nonfinite_response", "zero_total_variance", "ok"))
  expect_equal(out$calibrated$unresolved, data.frame(lower = .5, upper = .5))
  expect_equal(out$percentile$failures, 2)
  expect_true(is.na(out$percentile$lower))
  expect_error(hs_pedigree_h2_intervals(f$y, f$X, f$A, .5,
    Y_fitted = bad, Y_null = list(t(bad))), "matrix")
})

test_that("boundary and unidentified fits do not yield Wald intervals", {
  f <- hs_pedigree_h2_fixture()
  y <- rep(c(1, 1, -1, -1), 3)
  Y <- matrix(f$y, 12)
  out <- hs_pedigree_h2_intervals(y, f$X, f$A, 0, Y_fitted = Y, Y_null = list(Y))
  expect_identical(out$fit$h2, 0)
  expect_identical(out$wald$status, "boundary")
  expect_true(is.na(out$wald$lower))
  u <- hs_pedigree_h2_intervals(f$y, f$X, diag(12), .5, Z = Y)
  expect_identical(u$wald$status, "unidentified_ratio")
  expect_identical(u$calibrated$status, "unresolved")
})

test_that("exact faces and a singular upper endpoint survive inversion", {
  f <- hs_pedigree_h2_fixture()
  set.seed(523)
  for (h in c(0, 1)) {
    # Family differences maximise relatedness, sibling contrasts minimise it.
    y <- if (h == 1) {
      c(1, 1, -1, -1, rep(1, 4), rep(-1, 4))
    } else {
      rep(c(1, 1, -1, -1), 3)
    }
    b <- hs_pedigree_h2_intervals(y, f$X, f$A, c(0, 1), B = 19)
    expect_identical(b$fit$h2, h)
    expect_identical(b$wald$status, "boundary")
    expect_equal(b$calibrated$tests[[h + 1]]$p_value, 1)
  }
  S <- f$A
  S[12, ] <- S[1, ]
  S[, 12] <- S[, 1]
  s <- hs_pedigree_h2_intervals(f$y, f$X, S, c(0, 1), B = 19)
  expect_identical(s$calibrated$tests[[2]]$status, "singular_covariance")
  expect_equal(s$profile$unresolved, data.frame(lower = 1, upper = 1))
  expect_equal(s$calibrated$unresolved, s$profile$unresolved)
})
