test_that("calibrated pedigree heritability uses exact constrained REML fits", {
  f <- hsquared:::hs_pedigree_h2_fixture()
  set.seed(62)
  before <- .Random.seed
  grid <- c(0, .55, 1)
  ci <- calibrated_confset(f$y, f$X, f$A, grid, nsim = 9L)
  expect_identical(.Random.seed, before)
  expect_true(ci$experimental)
  expect_identical(ci$target, "heritability")
  expect_identical(ci$fit_status, "ok")
  expect_equal(ci$estimate, 0.67897784, tolerance = 1e-6)
  expect_equal(ci$tests[[1]]$null$va, 0)
  expect_equal(ci$tests[[3]]$null$ve, 0)

  for (i in seq_along(grid)) {
    observed <- ci$tests[[i]]$null
    V <- observed$va * f$A + observed$ve * diag(length(f$y))
    L <- t(chol(V))
    wx <- forwardsolve(L, f$X)
    wy <- forwardsolve(L, f$y)
    fit <- qr(wx)
    residual <- qr.resid(fit, wy)
    df <- length(residual) - ncol(f$X)
    direct <- -sum(log(diag(L))) - sum(log(abs(diag(qr.R(fit))))) -
      (sum(residual^2) + df * log(2 * pi)) / 2
    expect_equal(observed$loglik, direct, tolerance = 1e-9)
    expect_equal(observed$h2, grid[i])
  }

  panels <- lapply(ci$tests, `[[`, "Y_boot")
  panels[[2]][, 1] <- NA_real_
  replay <- calibrated_confset(f$y, f$X, f$A, grid, nsim = 9L, draws = panels)
  expect_equal(replay$tests[[2]]$failures, 1)
  expect_equal(replay$tests[[2]]$p_upper - replay$tests[[2]]$p_lower, 0.1)
  expect_identical(replay$tests[[1]]$refits, ci$tests[[1]]$refits)
})

test_that("calibrated pedigree heritability reports unavailable candidates", {
  f <- hsquared:::hs_pedigree_h2_fixture()
  call <- function(y, A) calibrated_confset(y, f$X, A, c(0, 1), nsim = 3L)
  flat <- call(f$y, diag(length(f$y)))
  expect_identical(flat$fit_status, "unidentified_ratio")
  expect_true(is.na(flat$estimate))
  expect_true(all(flat$decisions == "unresolved"))
  expect_identical(call(drop(f$X %*% c(3, 2)), f$A)$fit_status, "zero_total_variance")

  singular <- f$A
  singular[, 12] <- singular[, 11]
  singular[12, ] <- singular[11, ]
  boundary <- call(f$y, singular)
  expect_identical(boundary$fit_status, "ok")
  expect_identical(boundary$tests[[2]]$status, "singular_covariance")
  expect_identical(boundary$decisions[[2]], "unresolved")
  expect_equal(boundary$tests[[2]]$B, 0)
  expect_error(calibrated_confset(f$y, f$X, f$A, c(0, 0)), "strictly increasing")
  expect_error(calibrated_confset(f$y, f$X, f$A, nsim = 0), "positive integer")
  expect_error(calibrated_confset(f$y, f$X, f$A, draws = list()), "response matrix")
})

test_that("additive variance fixes Va in original units and refits Ve", {
  f <- hsquared:::hs_pedigree_h2_fixture()
  residual <- qr.resid(qr(f$X), f$y)
  outer <- 2 * sum(residual^2) / min(eigen(f$A, symmetric = TRUE)$values)
  grid <- c(0, .3, outer)
  ci <- calibrated_confset(f$y, f$X, f$A, grid,
                           target = "additive_variance", nsim = 5L)
  expect_identical(ci$target, "additive_variance")
  expect_true(ci$upper_tail_unresolved)
  expect_identical(ci$status, "unresolved_upper_tail")
  expect_equal(ci$estimate, ci$fit$va)
  expect_equal(ci$tests[[1]]$null$ve, sum(residual^2) / (length(f$y) - ncol(f$X)))
  expect_equal(ci$tests[[3]]$null$ve, 0)
  expect_equal(vapply(ci$tests, function(test) test$null$va, numeric(1)), grid)

  direct <- function(ve, va) {
    L <- t(chol(va * f$A + ve * diag(length(f$y))))
    wx <- forwardsolve(L, f$X)
    wy <- forwardsolve(L, f$y)
    fit <- qr(wx)
    residual <- qr.resid(fit, wy)
    df <- length(residual) - ncol(f$X)
    sum(log(diag(L))) + sum(log(abs(diag(qr.R(fit))))) +
      (sum(residual^2) + df * log(2 * pi)) / 2
  }
  for (i in seq_along(grid)) {
    null <- ci$tests[[i]]$null
    oracle <- stats::optimize(direct, c(1e-12, 2*sum(residual^2)), va=grid[i])
    reference <- min(oracle$objective, if (grid[i] > 0) direct(0, grid[i]) else Inf)
    expect_equal(-null$loglik, reference, tolerance = 1e-9)
    expect_equal(-null$loglik, direct(null$ve, grid[i]), tolerance = 1e-9)
  }
  expect_error(calibrated_confset(f$y, f$X, f$A, target="additive_variance"),
               "variance grid")
})

test_that("calibrated correlation matches a paired REML solution and flags zero variance", {
  # Four equal pairs give K eigenvalues 2 (pair means) and 0 (differences).
  # Removing the intercept leaves 3 mean contrasts and 4 pair differences.
  a <- rep(c(-1, -1, 1, 1), each = 2L)
  b <- rep(c(-1, 1, -1, 1), each = 2L)
  e <- rep(c(-.5, .5), 4L)
  Y <- cbind(a + e, .5 * a + b + a * e)
  X <- matrix(1, 8L, 1L)
  K <- kronecker(diag(4), matrix(1, 2L, 2L))
  # The difference covariance is I/2. Subtract it from the mean-contrast
  # covariance and divide by 2 to obtain the structured covariance.
  P <- matrix(c(13, 8, 8, 17), 2L) / 12
  rho <- P[1, 2] / sqrt(P[1, 1] * P[2, 2])
  grid <- c(-1, rho, 1)
  panels <- rep(list(cbind(c(Y), c(Y))), length(grid))
  result <- calibrated_correlation_set(Y, X, K, grid = grid, nsim = 2L, draws = panels)
  expect_true(result$experimental)
  expect_identical(result$fit_status, "ok")
  expect_equal(result$estimate, rho, tolerance = 1e-6)
  expect_lt(abs(result$tests$lr[2]), 1e-7)
  expect_identical(result$tests$status[2], "retain")
  expect_identical(result$tests$failed[2], 0L)

  # The first trait has no between-pair variation. Its structured
  # correlation is undefined, even when the observed traits have variation.
  zero <- calibrated_correlation_set(cbind(e, b + a * e), X, K, grid = grid, nsim = 2L)
  expect_identical(zero$fit_status, "undefined_target")
  expect_true(is.na(zero$estimate))
  expect_true(all(zero$tests$skipped == 2L))
})
