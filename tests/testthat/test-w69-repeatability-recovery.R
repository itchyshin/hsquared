source(system.file(
  "tools", "multivariate_repeatability.R", package = "hsquared", mustWork = TRUE
), local = TRUE)
source(system.file(
  "comparator-scripts", "lme4", "multivariate-animal.R",
  package = "hsquared", mustWork = TRUE
), local = TRUE)

# Deliberately different trait ratios and unsorted IDs. The permanent
# covariance is rank one, a valid boundary fit for this study.
w69_repeatability_fit <- function() {
  traits <- c("size", "mass")
  ids <- c("z", "a")
  payload <- list(
    Y = matrix(1:8, 4L), X = matrix(1, 4L, 1L), ids = ids,
    pedigree = list(id = ids),
    metadata = list(trait_names = traits, fixed_colnames = "(Intercept)")
  )
  G <- matrix(c(2, -1, -1, 3), 2L)
  P <- matrix(c(1, 2, 2, 4), 2L)
  R <- diag(c(2, 3))
  raw <- list(
    traits = traits, breeding_ids = ids, pe_ids = ids,
    breeding_traits = traits, pe_traits = traits,
    genetic_covariance = G, permanent_covariance = P, residual_covariance = R,
    genetic_correlation = stats::cov2cor(G),
    permanent_correlation = stats::cov2cor(P), residual_correlation = diag(2),
    beta = matrix(c(4, 5), 1L), breeding_values = matrix(1:4, 2L),
    pe_values = matrix(5:8, 2L), heritability = c(0.4, 0.3),
    repeatability = c(0.6, 0.7), converged = TRUE, iterations = 20L, loglik = -12
  )
  structure(list(
    spec = list(target = "multivariate_repeatability"),
    result = hsquared:::hs_normalize_multivariate_repeatability_result(raw, payload)
  ), class = "hsquared_fit")
}

w69_check <- function(fit) {
  mvpe_recovery(fit, c("z", "a"), c("size", "mass"))
}

test_that("the recovery study checks both traits and aligns extractors by label", {
  fit <- w69_repeatability_fit()
  x <- w69_check(fit)
  expect_equal(x$h2, c(size = 0.4, mass = 0.3))
  expect_equal(x$repeatability, c(size = 0.6, mass = 0.7))
  expect_equal(unname(x$ebv), matrix(1:4, 2))
  expect_equal(unname(x$pe), matrix(5:8, 2))
  expect_identical(rownames(x$ebv), c("z", "a"))
  expect_equal(x$G0[1, 2], -1)
  expect_equal(x$P0[1, 2], 2)
  for (key in c(
    "breeding_values", "permanent_effects", "fixed_effects",
    "heritability", "repeatability", "variance_components"
  )) {
    tab <- fit$result[[key]]
    fit$result[[key]] <- tab[rev(seq_len(nrow(tab))), ]
  }
  expect_equal(w69_check(fit), x)
})

test_that("a failed or incorrectly routed recovery fit cannot be reported", {
  expect_error(
    mvpe_recovery(w69_repeatability_fit(), c("z", "z"), c("size", "mass")),
    "unique"
  )
  for (flag in list(FALSE, NULL, NA, 1L)) {
    bad <- w69_repeatability_fit()
    bad$result$converged <- flag
    expect_error(w69_check(bad), "converg")
  }
  bad <- w69_repeatability_fit()
  bad$result$diagnostics$target <- "multivariate_reml"
  expect_error(w69_check(bad), "multivariate_repeatability")
  bad <- w69_repeatability_fit()
  bad$result$loglik <- -Inf
  expect_error(w69_check(bad), "likelihood")
})

test_that("comparison rejects misaligned effects, large deltas and failed fits", {
  observed <- w69_check(w69_repeatability_fit())
  ref <- c(observed, list(converged = TRUE))
  compare <- function(x) mv_lme4_compare(observed, x, permanent = TRUE)
  expect_equal(max(compare(ref)), 0)
  bad <- ref
  bad$converged <- FALSE
  expect_error(compare(bad), "converge")
  bad <- ref
  bad$pe[2, 1] <- bad$pe[2, 1] + 0.00011
  expect_error(compare(bad), "pe differs")
  bad <- ref
  bad$loglik <- bad$loglik - 2e-6
  expect_error(compare(bad), "loglik differs")
  bad <- ref
  rownames(bad$ebv) <- rev(rownames(bad$ebv))
  expect_error(compare(bad), "ebv")
  bad <- ref
  bad$P0 <- NULL
  expect_error(compare(bad), "P0")
  bad <- ref
  bad$beta[1, 2] <- Inf
  expect_error(compare(bad), "beta")
})

test_that("invalid covariance or derived quantities cannot pass the recovery check", {
  for (key in c("genetic_covariance", "permanent_covariance", "residual_covariance")) {
    for (value in list(NA_real_, 9, Inf)) {
      bad <- w69_repeatability_fit()
      bad$result[[key]][2, 1] <- bad$result[[key]][1, 2] <- value
      expect_error(w69_check(bad), "covariance")
    }
    bad <- w69_repeatability_fit()
    bad$result[[key]][2, 1] <- -0.5
    expect_error(w69_check(bad), "covariance")
    bad <- w69_repeatability_fit()
    colnames(bad$result[[key]]) <- c("mass", "size")
    expect_error(w69_check(bad), "covariance")
  }
  for (key in c("variance_components", "heritability", "repeatability")) {
    bad <- w69_repeatability_fit()
    bad$result[[key]]$estimate[2] <- 0.9
    expect_error(w69_check(bad), key)
    bad$result[[key]]$estimate[2] <- NA_real_
    expect_error(w69_check(bad), key)
  }
  for (key in c("genetic_correlation", "permanent_correlation", "residual_correlation")) {
    bad <- w69_repeatability_fit()
    bad$result[[key]][1, 2] <- bad$result[[key]][2, 1] <- 0.2
    expect_error(w69_check(bad), "correlation")
  }
  for (key in c("permanent_effects", "breeding_values")) {
    bad <- w69_repeatability_fit()
    bad$result[[key]]$value[4] <- Inf
    expect_error(w69_check(bad), key)
    bad$result[[key]] <- bad$result[[key]][c(1, 2, 3, 3), ]
    expect_error(w69_check(bad), key)
  }
})

test_that("live repeatability estimates and animal effects agree with lme4", {
  hs_require_bridge("multivariate repeatability comparator")
  skip_if_not_installed("lme4")
  fx <- hs_237_simulate_mvpe(seed = 20260926L)
  fit <- hs_237_fit_mvpe(fx)
  obs <- mvpe_recovery(fit, fx$ped$id, c("y1", "y2"))
  ref <- mv_lme4_reml(
    fx$ped, fx$dat$id, as.matrix(fx$dat[c("y1", "y2")]),
    matrix(1, nrow(fx$dat), dimnames = list(NULL, "(Intercept)")),
    permanent = TRUE
  )
  expect_true(ref$converged)
  expect_true(ref$singular)
  differences <- mv_lme4_compare(obs, ref, permanent = TRUE)
  expect_lt(differences[["loglik"]], 1e-6)
  expect_lt(max(differences), 1e-4)
  expect_lt(min(eigen(obs$P0, symmetric = TRUE)$values), 1e-6)
  expect_gt(max(abs(obs$ebv - obs$pe)), 1)
})
