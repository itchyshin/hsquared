# #10: the fitter must never see the serialized Julia estimates. The full
# covariance comparison uses the Phase 4 absolute 8e-5 comparator bound.
w67_tool <- function(...) {
  env <- new.env(parent = environment())
  sys.source(system.file(..., package = "hsquared", mustWork = TRUE), env)
  env
}

w67_fixture <- function() {
  testthat::test_path("fixtures", "phase4_multitrait_parity")
}

w67_nlme <- function() {
  w67_tool("comparator-scripts", "nlme", "multivariate-animal.R")
}

w67_recovery <- function() {
  w67_tool("tools", "multivariate_recovery.R")
}

test_that("only the recorded recovery study requests space for two 840-square matrices", {
  control <- w67_recovery()$mv_recovery_control()
  args <- hsquared:::hs_engine_control_forwarding(control, "multivariate")
  expect_identical(control$engine, "julia")
  expect_identical(control$engine_control$target, "multivariate")
  expect_identical(args$initial, list(G0 = diag(2), R0 = diag(2)))
  expect_equal(args$max_dense_cells, 1411200)
  expect_null(hs_control()$engine_control$max_dense_cells)
})

w67_example <- function() {
  truth <- cbind(y1 = c(1, 4, 3, 6), y2 = c(5, 2, 7, 1))
  rownames(truth) <- c("1", "2", "3", "4")
  G <- matrix(c(3, -1, -1, 2), 2, dimnames = list(colnames(truth), colnames(truth)))
  R <- G
  diag(R) <- c(2, 3)
  result <- list(
    converged = TRUE,
    genetic_covariance = G,
    residual_covariance = R,
    genetic_correlation = stats::cov2cor(G),
    heritability = data.frame(trait = c("y1", "y2"), estimate = c(0.6, 0.4)),
    breeding_values = data.frame(
      id = rep(1:4, 2),
      trait = rep(c("y1", "y2"), each = 4),
      value = c(truth[, 1], -truth[, 2])
    )
  )
  list(fit = structure(list(result = result), class = "hsquared_fit"), truth = truth)
}

test_that("recovery aligns animals, both covariance axes and h2 by name", {
  score <- w67_recovery()$mv_recovery_score
  ex <- w67_example()
  original <- score(ex$fit, ex$truth)
  expect_equal(original$ebv_accuracy, c(y1 = 1, y2 = -1))
  expect_equal(original$rg, -1 / sqrt(6))
  expect_equal(unname(original$h2), c(0.6, 0.4))
  r <- ex$fit$result
  r$breeding_values <- r$breeding_values[c(5, 1, 6, 7, 3, 2, 8, 4), ]
  r$breeding_values$id <- factor(r$breeding_values$id)
  r$heritability <- r$heritability[2:1, ]
  r$genetic_covariance <- r$genetic_covariance[2:1, 2:1]
  r$residual_covariance <- r$residual_covariance[2:1, 2:1]
  ex$fit$result <- r
  expect_equal(score(ex$fit, ex$truth), original)
})

test_that("the recovery gate never scores an incomplete or ambiguous fit", {
  score <- w67_recovery()$mv_recovery_score
  ex <- w67_example()
  change <- function(field, value) {
    fit <- ex$fit
    fit$result[[field]] <- value
    score(fit, ex$truth)
  }
  expect_null(change("converged", FALSE))
  for (flag in list(NULL, NA, 1L, c(TRUE, FALSE))) {
    expect_error(change("converged", flag), "converged")
  }
  bv <- ex$fit$result$breeding_values
  for (bad in list(
    bv[-c(4, 8), ], rbind(bv, bv[1, ]), bv[c(1:7, 7), ],
    transform(bv, id = replace(id, 1, 99)),
    transform(bv, trait = replace(trait, 1, "other")),
    transform(bv, value = replace(value, 1, NA_real_)),
    transform(bv, value = replace(value, 1, Inf)),
    transform(bv, value = rep(0, 8))
  )) {
    expect_error(change("breeding_values", bad), "EBV")
  }
  expect_error(score(ex$fit, unname(ex$truth)), "truth")
  expect_error(score(ex$fit, ex$truth * 0), "truth")
  r <- ex$fit$result
  expect_error(change("heritability", r$heritability[c(1, 1), ]), "heritability")
  expect_error(change("heritability", transform(r$heritability, estimate = 0.5)), "heritability")
  expect_error(change("genetic_correlation", abs(r$genetic_correlation)), "correlation")
  expect_error(change("genetic_covariance", unname(r$genetic_covariance)), "G0")
  expect_error(change("residual_covariance", r$residual_covariance * Inf), "R0")
  R <- r$residual_covariance
  R[1, 2] <- R[2, 1] <- 3
  expect_error(change("residual_covariance", R), "positive semidefinite")
  R[1, 2] <- R[2, 1] <- -sqrt(6)
  expect_equal(change("residual_covariance", R)$R0, R)
})

test_that("nlme independently estimates the complete Phase 4 Julia REML target", {
  skip_if_not_installed("nlme")
  ref <- w67_nlme()
  out <- ref$compare_phase4(w67_fixture())
  expect_true(out$pass)
  expect_named(out$delta, c("G0", "R0", "beta", "h2", "ebv", "rg", "re", "loglik"))
  expect_lt(max(out$delta), 8e-5)
  expect_lt(out$delta[["loglik"]], 1e-6)
  expect_gt(abs(out$fit$R0[1, 2]), 2e-4)
  expect_equal(dim(out$fit$ebv), c(20L, 2L))
  expect_equal(out$fit$method, "REML")
})

test_that("the comparator detects displaced EBVs and a diagonal residual shortcut", {
  skip_if_not_installed("nlme")
  ref <- w67_nlme()
  path <- withr::local_tempdir()
  file.copy(list.files(w67_fixture(), full.names = TRUE), path)
  change <- function(file, index, value) {
    file <- file.path(path, file)
    x <- utils::read.csv(file)
    x[index, 2] <- value
    utils::write.csv(x, file, row.names = FALSE)
  }
  change("expected_ebv.csv", 1, 9)
  change("expected_residual_covariance.csv", 2, 0)
  out <- ref$compare_phase4(path)
  expect_false(out$pass)
  expect_gt(out$delta[["ebv"]], 8)
  expect_gt(out$delta[["R0"]], 2e-4)
  ebv <- utils::read.csv(file.path(path, "expected_ebv.csv"))
  ebv$animal[1] <- ebv$animal[2]
  utils::write.csv(ebv, file.path(path, "expected_ebv.csv"), row.names = FALSE)
  expect_error(ref$compare_phase4(path), "identifiers")
})

test_that("the relationship recursion is keyed, including single parents and inbreeding", {
  a <- w67_nlme()$pedigree_matrix
  p <- data.frame(animal = c("child", "half", "parent"),
                  sire = c("half", "parent", "0"), dam = c("parent", NA, "0"))
  expect_equal(unname(a(p)), matrix(c(
    1.25, 0.75, 0.75, 0.75, 1, 0.5, 0.75, 0.5, 1
  ), 3))
  expect_error(a(rbind(p, p[1, ])), "unique")
  expect_error(a(transform(p, sire = c("absent", "parent", "0"))), "unknown")
  expect_error(a(transform(p, sire = c("half", "child", "0"))), "cycle")
})

w67_panel <- function() {
  read <- function(file) utils::read.csv(file.path(w67_fixture(), file))
  ped <- read("pedigree.csv")
  d <- read("phenotypes.csv")
  # Founder f1 has descendants but no phenotype. The remaining animals have
  # different visit counts. Both off-diagonals are now appreciably negative.
  d <- d[-c(1:4, 11, 22, 45, 48, 61), ]
  d$trait2 <- d$trait2 - 0.35 * d$trait1
  list(ped = ped, d = d)
}

test_that("record rotation keeps both designs and all ancestral predictions aligned", {
  skip_if_not_installed("nlme")
  compare <- w67_nlme()$fit_nlme
  fx <- w67_panel()
  d <- fx$d
  ped <- fx$ped
  a <- compare(ped, d)
  b <- compare(ped[20:1, ], d[order(d$x, d$record), ])
  expect_lt(max(abs(a$ebv - b$ebv[ped$animal, ])), 8e-5)
  expect_gt(abs(a$ebv["f1", "trait1"]), 0.005)
  for (field in c("G0", "R0", "beta", "loglik", "h2")) {
    expect_lt(max(abs(a[[field]] - b[[field]])), 8e-5)
  }
  expect_error(compare(ped, transform(d, x = 1)), "rank")
  expect_error(compare(ped, transform(d, animal = "absent")), "animal")
  expect_error(compare(ped, transform(d, trait2 = NA_real_)), "finite")
  # One unrelated animal per row makes the two covariance terms identical.
  founders <- data.frame(animal = seq_len(nrow(d)), sire = 0, dam = 0)
  expect_error(
    compare(founders, transform(d, animal = seq_len(nrow(d)))),
    "not identifiable"
  )
})

test_that("a change of trait units transforms the complete restricted likelihood", {
  skip_if_not_installed("nlme")
  fx <- w67_panel()
  compare <- w67_nlme()$fit_nlme
  a <- compare(fx$ped, fx$d)
  # Swap the traits and negate and double the first one. Each trait loses
  # two fixed-effect degrees of freedom in the REML Jacobian.
  Tmat <- matrix(c(0, 1, -2, 0), 2)
  d <- transform(fx$d, trait1 = trait2, trait2 = -2 * trait1)
  b <- compare(fx$ped, d)
  for (field in c("G0", "R0")) {
    expect_lt(max(abs(b[[field]] - t(Tmat) %*% a[[field]] %*% Tmat)), 8e-5)
  }
  expect_lt(max(abs(b$ebv - a$ebv %*% Tmat)), 8e-5)
  expect_lt(max(abs(b$beta - a$beta %*% Tmat)), 8e-5)
  expect_lt(max(abs(b$h2 - rev(a$h2))), 8e-5)
  expect_lt(abs(b$loglik - a$loglik + (nrow(d) - 2) * log(2)), 1e-6)
})

test_that("live R-Julia and independent nlme REML agree on an unbalanced pedigree", {
  skip_if_not_installed("nlme")
  hs_require_bridge("Wave 67 multivariate REML")
  fx <- w67_panel()
  d <- fx$d
  ped <- fx$ped
  ref <- w67_nlme()$fit_nlme(ped, d)
  names(ped)[1] <- "id"
  ped$sire[ped$sire == "0"] <- NA
  ped$dam[ped$dam == "0"] <- NA
  # The warning is intentional. Both fits use only additive and residual effects.
  expect_warning(
    fit <- hsquared(
      cbind(trait1, trait2) ~ x + animal(1 | animal, pedigree = ped),
      data = d, REML = TRUE,
      control = w67_recovery()$mv_recovery_control()
    ),
    "repeated records"
  )
  expect_true(fit$result$converged)
  expect_lt(max(abs(ref$G0 - genetic_covariance(fit))), 8e-5)
  expect_lt(max(abs(ref$R0 - residual_covariance(fit))), 8e-5)
  expect_lt(max(abs(ref$beta - matrix(fixef(fit)$estimate, 2))), 8e-5)
  expect_lt(max(abs(ref$h2 - heritability(fit)$estimate)), 8e-5)
  expect_lt(abs(ref$loglik - fit$result$loglik), 1e-6)
  ebv <- w67_recovery()$mv_ebv_matrix(breeding_values(fit), ped$id, colnames(ref$ebv))
  expect_identical(dimnames(ebv), dimnames(ref$ebv))
  expect_lt(max(abs(ref$ebv - ebv)), 8e-5)
  expect_lt(abs(ref$rg - genetic_correlation(fit)[1, 2]), 8e-5)
  expect_lt(abs(ref$re - residual_correlation(fit)[1, 2]), 8e-5)
})
