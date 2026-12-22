mv_aic_fit <- function(Y) {
  payload <- list(
    Y = Y,
    X = matrix(1, nrow = nrow(Y), ncol = 1),
    ids = letters[seq_len(nrow(Y))],
    metadata = list(fixed_colnames = "(Intercept)", trait_names = colnames(Y))
  )
  raw <- list(
    genetic_covariance = diag(2),
    residual_covariance = diag(2),
    genetic_correlation = diag(2),
    residual_correlation = diag(2),
    heritability = c(0.5, 0.5),
    beta = matrix(c(1, 2), nrow = 1),
    breeding_ids = payload$ids,
    breeding_traits = c("y1", "y2"),
    breeding_values = matrix(0, nrow(Y), 2),
    loglik = -10,
    converged = TRUE,
    iterations = 10L,
    traits = c("y1", "y2"),
    genetic_structure = "unstructured"
  )
  hsquared:::hs_new_fit(
    spec = list(method = "REML", family = list(family = "gaussian"), target = "multivariate"),
    payload = payload,
    result = hsquared:::hs_normalize_multivariate_result(raw, payload)
  )
}

test_that("AIC comparison of multivariate fits checks the response matrix Y", {
  Y1 <- matrix(1:8, 4, 2, dimnames = list(NULL, c("y1", "y2")))
  Y2 <- matrix(101:108, 4, 2, dimnames = list(NULL, c("y1", "y2")))
  f1 <- mv_aic_fit(Y1)
  f2 <- mv_aic_fit(Y2)
  expect_null(f1$payload$y)
  expect_error(stats::AIC(f1, f2), "matching data")
  same <- stats::AIC(f1, mv_aic_fit(Y1))
  expect_s3_class(same, "data.frame")
  expect_equal(nrow(same), 2L)
})
