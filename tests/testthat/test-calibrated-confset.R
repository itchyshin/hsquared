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
