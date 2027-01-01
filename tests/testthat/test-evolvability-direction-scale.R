test_that("evolvability directions are normalized without overflow or underflow", {
  mk_fit <- function(G) structure(list(result = list(genetic_covariance = G)), class = "hsquared_fit")
  G <- matrix(c(2, 0.5, 0.5, 1), 2, 2)
  fit <- mk_fit(G)
  for (metric in list(evolvability, respondability, conditional_evolvability, autonomy)) {
    ref <- metric(fit, c(1, 1))
    expect_equal(metric(fit, c(1e200, 1e200)), ref)
    expect_equal(metric(fit, c(1e-200, 1e-200)), ref)
    expect_equal(metric(fit, c(-3, -3)), metric(fit, c(-1, -1)))
  }
  expect_error(evolvability(fit, c(0, 0)), "nonzero direction")
})
