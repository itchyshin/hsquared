# The scale of G changes with the measurement units. Divide before comparing
# so an absolute tolerance cannot turn a spurious zero into a pass.
w47_g_fit <- function(G) {
  structure(list(result = list(genetic_covariance = G)), class = "hsquared_fit")
}

test_that("directional and inverse metrics retain their units at extreme scales", {
  G <- matrix(c(4, 1, 1, 3), 2)
  b <- c(1, 2)
  # G b = (6, 7), det(G) = 11, b' adj(G) b = 15, b'b = 5.
  for (s in c(1e-300, 1, 1e300)) {
    fit <- w47_g_fit(s * G)
    expect_equal(evolvability(fit, b) / s, 4, tolerance = 1e-12)
    expect_equal(respondability(fit, b) / s, sqrt(17), tolerance = 1e-12)
    expect_equal(conditional_evolvability(fit, b) / s, 11 / 3, tolerance = 1e-12)
    expect_equal(autonomy(fit, b), 11 / 12, tolerance = 1e-12)
    expect_equal(variance_along_gradient(fit, b, FALSE) / s, 20, tolerance = 1e-12)
    expect_equal(mean_evolvability(fit) / s, 3.5, tolerance = 1e-12)
    expect_equal(g_max(fit)$eigenvalue / s, (7 + sqrt(5)) / 2, tolerance = 1e-12)
  }
})

test_that("genetic covariance checks detect violations at each trait's scale", {
  for (s in c(1e-200, 1e200)) {
    asym <- matrix(c(2, 0.01, 0, 1), 2) * s
    expect_error(eigen_G(w47_g_fit(asym)), "symmetric")
    expect_error(eigen_G(w47_g_fit(diag(c(1, -0.001)) * s)), "semidefinite")
  }
  # Overall eigenvalue tolerance alone cannot detect the impossible
  # correlation of 2 in this matrix, or covariance with a zero-variance trait.
  bad <- matrix(c(1e16, 2, 2, 1e-16), 2)
  expect_error(mean_evolvability(w47_g_fit(bad)), "trait scaling")
  bad[2, 2] <- 0
  expect_error(g_max(w47_g_fit(bad)), "zero covariance")
  almost <- matrix(c(1, 1e-14, 0, 0), 2)
  expect_error(eigen_G(w47_g_fit(almost)), "zero covariance")
  dimnames(bad) <- list(c("a", "b"), c("b", "a"))
  expect_error(eigen_G(w47_g_fit(bad)), "trait order")
  expect_error(g_max(w47_g_fit(matrix(numeric(), 0, 0))), "nonempty")
  expect_error(eigen_G(w47_g_fit(matrix(1.7e308, 2, 2))), "finite")

  # Rank deficiency is legitimate for the non-inverse metrics.
  fit <- w47_g_fit(diag(c(1, -1e-14, 0)))
  expect_equal(eigen_G(fit)$values, c(1, 0, 0))
  expect_equal(evolvability(fit, c(0, 1, 0)), 0)
  expect_equal(respondability(w47_g_fit(matrix(0, 2, 2)), c(1, 1)), 0)
})

test_that("only inverse metrics enforce the Julia condition limit", {
  limit <- 1 / sqrt(.Machine$double.eps)
  for (s in c(1e-200, 1, 1e200)) {
    ok <- w47_g_fit(diag(c(1, 1 / limit)) * s)
    ill <- w47_g_fit(diag(c(1, 0.5 / limit)) * s)
    expect_equal(autonomy(ok, c(0, 1)), 1, tolerance = 1e-12)
    expect_equal(evolvability(ill, c(1, 0)) / s, 1)
    expect_error(conditional_evolvability(ill, c(1, 0)), "ill-conditioned")
    expect_error(autonomy(ill, c(1, 0)), "ill-conditioned")
  }
  expect_error(autonomy(w47_g_fit(matrix(0, 2, 2)), c(1, 0)), "positive-definite")
})

test_that("finite eigenvalues, means and plot shares survive an overflowing trace", {
  fit <- w47_g_fit(diag(c(1.5e308, 1e308)))
  expect_equal(mean_evolvability(fit) / 1e308, 1.25)
  expect_equal(eigen_G(fit)$values / 1e308, c(1.5, 1))
  expect_equal(respondability(fit, c(1, 0)) / 1e308, 1.5)
  expect_equal(conditional_evolvability(fit, c(1, 0)) / 1e308, 1.5)
  p <- ggplot2::autoplot(fit, "g_geometry")
  expect_equal(p$data$variance_explained, c(0.6, 0.4))
  expect_equal(p$data$label, c("60%", "40%"))
})

test_that("raw gradients reject overflow and require an explicit logical flag", {
  fit <- w47_g_fit(diag(2))
  for (flag in list(NA, NULL, 0, "FALSE", c(TRUE, FALSE))) {
    expect_error(variance_along_gradient(fit, c(3, 4), flag), "normalize")
  }
  expect_equal(variance_along_gradient(fit, c(0, 0), FALSE), 0)
  expect_equal(variance_along_gradient(fit, c(3, 4), FALSE), 25)
  expect_error(variance_along_gradient(fit, c(1e200, 0), FALSE), "finite")
  null <- w47_g_fit(matrix(c(1, -1, -1, 1), 2))
  expect_equal(variance_along_gradient(null, c(1e200, 1e200), FALSE), 0)
})

test_that("scaled G metrics and refusal boundaries agree with HSquared.jl", {
  hs_require_bridge("G-matrix parity")
  hsquared:::hs_julia_setup(hsquared:::hs_default_julia_project())
  b <- c(1, 2)
  JuliaCall::julia_assign("w47_beta", b)
  for (s in c(1e-250, 1e300)) {
    G <- matrix(c(4, 1, 1, 3), 2) * s
    fit <- w47_g_fit(G)
    JuliaCall::julia_assign("w47_G", G)
    values <- JuliaCall::julia_eval(paste0(
      "[HSquared.evolvability(w47_G, w47_beta), ",
      "HSquared.respondability(w47_G, w47_beta), ",
      "HSquared.conditional_evolvability(w47_G, w47_beta), ",
      "HSquared.autonomy(w47_G, w47_beta)]"
    ))
    actual <- c(
      evolvability(fit, b), respondability(fit, b),
      conditional_evolvability(fit, b), autonomy(fit, b)
    )
    expect_equal(actual / values, rep(1, 4), tolerance = 1e-12)
  }
  for (G in list(
    diag(c(1, 1e-9)),
    matrix(c(1e16, 2, 2, 1e-16), 2),
    matrix(c(1, 1e-14, 0, 0), 2)
  )) {
    JuliaCall::julia_assign("w47_G", G)
    rejected <- JuliaCall::julia_eval(paste(
      "try HSquared.autonomy(w47_G, w47_beta); false",
      "catch err; err isa ArgumentError end"
    ))
    expect_true(rejected)
    expect_error(
      autonomy(w47_g_fit(G), b),
      "ill-conditioned|trait scaling|zero covariance"
    )
  }
})
