# External REML check. The comparator never receives Julia estimates as starts.
source(system.file(
  "comparator-scripts", "lme4", "multivariate-animal.R",
  package = "hsquared", mustWork = TRUE
), local = TRUE)

w69_fixture <- function(file) {
  utils::read.csv(
    testthat::test_path("fixtures", "phase4_multitrait_parity", file),
    stringsAsFactors = FALSE
  )
}

test_that("the lme4 design accounts for inbreeding and arbitrary pedigree order", {
  ped <- data.frame(
    id = c("child", "dad", "mom", "grandma"),
    sire = c("dad", NA, "dad", NA),
    dam = c("mom", NA, "grandma", NA)
  )
  A <- mv_pedigree_matrix(ped)
  expect_identical(rownames(A), ped$id)
  expect_equal(unname(A[1, ]), c(1.25, 0.75, 0.75, 0.25))
  expect_equal(A, t(A))
  ped$dam[3] <- NA
  expect_equal(mv_pedigree_matrix(ped)["mom", "dad"], 0.5)
  ped$sire[2] <- "child"
  expect_error(mv_pedigree_matrix(ped), "cycle")
  ped$sire[2] <- "unknown"
  expect_error(mv_pedigree_matrix(ped), "parent")
  ped$id[3] <- "dad"
  expect_error(mv_pedigree_matrix(ped), "unique")
})

test_that("lme4 REML matches the complete two-trait Julia target", {
  skip_if_not_installed("lme4")
  ped <- w69_fixture("pedigree.csv")
  names(ped)[1] <- "id"
  d <- w69_fixture("phenotypes.csv")
  Y <- as.matrix(d[c("trait1", "trait2")])
  X <- cbind(Intercept = 1, x = d$x)
  run <- mv_lme4_fixture(testthat::test_path("fixtures", "phase4_multitrait_parity"))
  fit <- run$fit
  expect_true(fit$converged)
  expect_false(fit$singular)
  expect_null(fit$P0)
  expect_null(fit$pe)
  expect_null(fit$repeatability)
  expect_identical(dimnames(fit$ebv), list(ped$id, colnames(Y)))
  expect_identical(names(fit$h2), colnames(Y))
  expect_identical(rownames(fit$beta), colnames(X))
  expect_named(run$differences, c("G0", "R0", "h2", "beta", "ebv", "loglik"))
  expect_lt(max(run$differences), 1e-4)
  meta <- w69_fixture("expected_metadata.csv")
  target <- as.numeric(meta$value[meta$key == "loglik"])
  expect_lt(abs(fit$loglik - target), 1e-6)
  expect_gt(abs(fit$R0[1, 2]), 1e-4)

  # Mix the traits so R12 is large. The Jacobian of the restricted
  # likelihood uses n - rank(X), not the total number of records.
  B <- matrix(c(0.6, 1.2, 1.4, -0.4), 2, 2)
  colnames(B) <- c("size", "mass")
  i <- rev(seq_len(nrow(d)))
  alt <- mv_lme4_reml(ped, d$animal[i], Y[i, ] %*% B, X[i, ])
  expect_identical(colnames(alt$ebv), colnames(B))
  expect_lt(max(abs(alt$G0 - t(B) %*% fit$G0 %*% B)), 1e-4)
  expect_lt(max(abs(alt$R0 - t(B) %*% fit$R0 %*% B)), 1e-4)
  expect_lt(max(abs(alt$beta - fit$beta %*% B)), 1e-4)
  expect_lt(max(abs(alt$ebv - fit$ebv %*% B)), 1e-4)
  shift <- (nrow(d) - ncol(X)) * log(abs(det(B)))
  expect_lt(abs(alt$loglik - fit$loglik + shift), 1e-6)
})

test_that("the complete-record comparator rejects incompatible designs", {
  ped <- data.frame(id = c("a", "b"), sire = NA, dam = NA)
  ids <- rep(ped$id, each = 3)
  Y <- cbind(y1 = 1:6, y2 = 6:1)
  X <- matrix(1, 6, 1)
  expect_error(mv_lme4_reml(ped, ids, Y, cbind(X, X)), "rank")
  saturated <- stats::model.matrix(~ 0 + factor(ids))
  expect_error(mv_lme4_reml(ped, ids, Y, saturated), "identif")
  expect_error(mv_lme4_reml(ped, ids, Y[, 1, drop = FALSE], X), "two")
  expect_error(mv_lme4_reml(ped, ids, Y, X, permanent = TRUE), "identif")
  expect_error(mv_lme4_reml(ped, c(ids[-1], "missing"), Y, X), "pedigree")
  Y[1, 2] <- NA_real_
  expect_error(mv_lme4_reml(ped, ids, Y, X), "finite")
})
