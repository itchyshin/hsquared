tool <- system.file("tools", "multivariate_reml_reference.R", package = "hsquared")
if (!nzchar(tool)) {
  tool <- test_path("..", "..", "inst", "tools", "multivariate_reml_reference.R")
}
source(tool, local = TRUE)

# Independent dense check in record order. The reference works in rotated
# animal means and within-animal contrasts, with no marginal covariance matrix.
test_that("balanced REML and both BLUPs match a dense solve after row permutations", {
  ids <- c("d", "b", "a", "c", "e", "f")
  A <- diag(6)
  A[1, 2] <- A[2, 1] <- .5
  A[2, 3] <- A[3, 2] <- .25
  dimnames(A) <- list(ids, ids)
  i <- c(2, 1, 6, 4, 3, 5, 1, 4, 6, 3, 2, 5, 6, 2, 4, 3, 5, 1)
  set.seed(63)
  X <- cbind(Intercept = 1, x = rnorm(length(i)))
  Y <- cbind(weight = rnorm(length(i)), length = rnorm(length(i)))
  G <- matrix(c(.7, -.18, -.18, .4), 2)
  P <- matrix(c(.3, .12, .12, .2), 2)
  R <- matrix(c(.6, .21, .21, .8), 2)
  Z <- diag(6)[i, ]
  F <- diag(2) %x% X
  for (perm in c(FALSE, TRUE)) {
    blocks <- list(G0 = G, R0 = R)
    if (perm) blocks$P0 <- P
    fit <- mv_reml_reference(Y, X, ids[i], A, permanent = perm, at = blocks)
    V <- G %x% A[i, i] + R %x% diag(length(i))
    if (perm) V <- V + P %x% tcrossprod(Z)
    Vi <- solve(V)
    H <- crossprod(F, Vi %*% F)
    b <- solve(H, crossprod(F, Vi %*% c(Y)))
    e <- c(Y) - F %*% b
    score <- matrix(Vi %*% e, ncol = 2L)
    logdet <- function(M) as.numeric(determinant(M)$modulus)
    ll <- -.5 * ((nrow(F) - ncol(F)) * log(2 * pi) +
      logdet(V) + logdet(H) + sum(e * (Vi %*% e)))
    expect_lt(abs(fit$loglik - ll), 1e-10)
    expect_lt(max(abs(c(fit$beta) - c(b))), 1e-10)
    expect_lt(max(abs(fit$ebv - A %*% crossprod(Z, score) %*% G)), 1e-10)
    expect_identical(rownames(fit$ebv), ids)
    if (perm) {
      expect_lt(max(abs(fit$pe - crossprod(Z, score) %*% P)), 1e-10)
    } else {
      expect_null(fit$pe)
    }
  }
})

test_that("the constrained refit reproduces the Julia repeatability boundary", {
  # HSquared.jl 19ffdc3, fit_multivariate_repeatability_reml with the
  # hs_237_fit_mvpe start, 1209 iterations. R starts from diagonal blocks.
  fx <- hs_237_simulate_mvpe(seed = 20260926L)
  q <- nrow(fx$ped)
  # Non-inbred founders and their offspring. Shared parents contribute 1/4.
  B <- diag(q)
  for (i in which(!is.na(fx$ped$sire))) {
    parents <- match(c(fx$ped$sire[i], fx$ped$dam[i]), fx$ped$id)
    B[i, parents] <- .5
    B[i, i] <- sqrt(.5)
  }
  A <- tcrossprod(B)
  dimnames(A) <- list(fx$ped$id, fx$ped$id)
  Y <- as.matrix(fx$dat[c("y1", "y2")])
  X <- matrix(1, nrow(Y), 1, dimnames = list(NULL, "Intercept"))
  fit <- mv_reml_reference(Y, X, fx$dat$id, A, permanent = TRUE)
  expect_lt(abs(fit$loglik + 877.7784358201857), 1e-6)
  expect_lt(max(abs(fit$G0 - c(1.53170082, -.12972829, -.12972829, .57506807))), 1e-4)
  expect_lt(max(abs(fit$P0 - c(.73763946, .49486931, .49486931, .33199926))), 1e-4)
  expect_lt(max(abs(fit$R0 - c(.85985039, .20877452, .20877452, .72639409))), 1e-4)
  expect_lt(max(abs(fit$beta - c(2.56643511, 2.03950174))), 1e-4)
  expect_lt(max(abs(fit$h2 - c(.48948785, .35205489))), 1e-4)
  expect_lt(max(abs(fit$repeatability - c(.72521636, .55530380))), 1e-4)
  expect_lt(max(abs(fit$ebv["s1", ] - c(-.05588216, .04807288))), 1e-4)
  expect_lt(max(abs(fit$pe["s1", ] - c(.60279542, .40440486))), 1e-4)
  expect_lt(abs(det(fit$P0)), 1e-6)
  expect_gte(min(eigen(fit$P0, symmetric = TRUE)$values), -1e-12)

  expect_error(mv_reml_reference(Y, X, rev(fx$dat$id)[-1], A), "records")
  expect_error(mv_reml_reference(Y[-1, ], X[-1, , drop = FALSE],
    fx$dat$id[-1], A), "balanced")
  expect_error(mv_reml_reference(Y, X, fx$dat$id, A[, q:1]), "labels")
  expect_error(mv_reml_reference(Y, X, fx$dat$id, diag(q), TRUE), "labels")
  A[] <- diag(q)
  expect_error(mv_reml_reference(Y, X, fx$dat$id, A, TRUE), "identif")
  Y[2, 1] <- NA_real_
  expect_error(mv_reml_reference(Y, X, fx$dat$id, A), "finite")
})

test_that("the supplied-covariance path distinguishes roundoff from indefiniteness", {
  A <- diag(2L)
  dimnames(A) <- list(c("a", "b"), c("a", "b"))
  X <- matrix(1, 4L, 1L, dimnames = list(NULL, "Intercept"))
  Y <- cbind(y1 = 1:4, y2 = c(1, 4, 5, 8))
  run <- function(P) {
    mv_reml_reference(Y, X, c("a", "a", "b", "b"), A, TRUE,
      at = list(G0 = diag(2L), P0 = P, R0 = diag(2L)))
  }
  expect_true(is.finite(run(tcrossprod(c(.5, .7)))$loglik))
  expect_error(run(matrix(c(1, 1.1, 1.1, 1), 2L)), "P0")
  A[] <- .5
  diag(A) <- 1
  expect_error(mv_reml_reference(Y, X, c("a", "a", "b", "b"), A, TRUE), "identif")
})
