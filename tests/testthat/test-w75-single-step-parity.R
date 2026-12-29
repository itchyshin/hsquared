# Source the same comparison that runs against the installed package.
ss_load <- function(dir, file) {
  path <- system.file(dir, file, package = "hsquared", mustWork = TRUE)
  sys.source(path, envir = parent.frame())
}
ss_load("tools", "single_step_reml_reference.R")
ss_load("comparator-scripts", "single-step.R")

test_that("pedigree recursion handles missing parents and labelled founder groups", {
  z <- ss_example()
  A <- ss_pedigree(z$ped)
  expect_equal(A["a", "b"], 0.5)
  expect_equal(A["f", "f"], 1.125)
  expect_equal(A["e", "s2"], 0.5)
  expect_equal(ss_pedigree(z$ped, z$group, 0 * z$Gamma), A)

  B <- ss_pedigree(z$ped, z$group, z$Gamma)
  expect_equal(B["s1", "s1"], 1 + 0.15 / 2)
  expect_equal(B["d1", "s2"], 0.45)
  expect_equal(B["d1", "s1"], 0.08)
  expect_equal(B["e", "e"], 1 + 0.45 / 2)
  expect_equal(B["e", "s2"], (1 + 0.45 / 2 + 0.45) / 2)
  expect_equal(B["a", "a"], 1 + 0.08 / 2)
  expect_equal(ss_pedigree(z$ped, rev(z$group), z$Gamma[2:1, 2:1]), B)
})

test_that("conditional H agrees with the precision update only on genotype IDs", {
  z <- ss_example()
  for (mf in c(FALSE, TRUE)) {
    ref <- ss_reference(z, mf)
    g <- rownames(z$markers)
    A <- ref$A
    A22 <- A[g, g]
    p <- colMeans(z$markers) / 2
    W <- sweep(z$markers, 2, 2 * p)
    G <- tcrossprod(W) / sum(2 * p * (1 - p))
    Gstar <- 0.8 * G + 0.2 * A22 + diag(0.06, length(g))
    Q <- solve(A)
    expect_gt(max(abs(Q[g, g] - solve(A22))), 0.1)
    Q[g, g] <- Q[g, g] + 1.15 * solve(Gstar) - 0.85 * solve(A22)
    expect_equal(solve(ref$H), Q, tolerance = 1e-11)
    expect_equal(rownames(ref$H), z$ped$id)
  }
  z$blend_weight <- 1
  z$tau <- z$omega <- 1
  z$ridge <- 0
  expect_equal(ss_reference(z, TRUE)$H, ss_pedigree(z$ped, z$group, z$Gamma),
               tolerance = 1e-12)
})

test_that("R reproduces direct HSquared.jl targets without loading Julia", {
  # HSquared.jl 19ffdc3, Julia 1.13.5. For ss_example() in pedigree order
  # use genomic_relationship_matrix on rows 2,3,5,7,10,11,12 and Gamma in
  # north/south order. Read Q from [metafounder_]single_step_inverse and
  # result_payload from fit_[metafounder_]single_step_reml (unit starts).
  # The last two columns concern s1, the animal without a phenotype.
  targets <- data.frame(
    mf = c(FALSE, TRUE),
    Q_d1_g = c(0.17184776632525, 0.14731482160017),
    Q_a_a = c(3.01908403483841, 3.19306391014294),
    H_e_e = c(0.97804415705342, 1.00907585344985),
    va = c(1.77851647539126, 1.91168874523824),
    ve = c(0.39331193903785, 0.39166277299977),
    ll = c(-32.57871659553945, -32.54501396170166),
    ebv = c(-0.83618006727001, -0.75655880003879),
    pev = c(0.86242383717531, 0.92436083730087)
  )
  for (i in seq_len(nrow(targets))) {
    pin <- targets[i, ]
    r <- ss_reference(ss_example(), pin$mf)
    Q <- solve(r$H)
    expect_equal(Q["d1", "g"], pin$Q_d1_g, tolerance = 1e-11)
    expect_equal(Q["a", "a"], pin$Q_a_a, tolerance = 1e-11)
    expect_equal(r$H["e", "e"], pin$H_e_e, tolerance = 1e-11)
    expect_lt(abs(r$loglik - pin$ll), 1e-8)
    expect_lt(abs(r$va - pin$va), 1e-6)
    expect_lt(abs(r$ve - pin$ve), 1e-6)
    expect_lt(abs(r$ebv["s1"] - pin$ebv), 1e-6)
    expect_lt(abs(r$pev["s1"] - pin$pev), 1e-6)
  }
})

test_that("REML predictions and PEV agree with a separate mixed-model solve", {
  z <- ss_example()
  r <- ss_reference(z, TRUE)
  y <- z$data$y
  X <- model.matrix(~ x, z$data)
  Z <- outer(z$data$id, rownames(r$H), "==") * 1
  D <- cbind(X, Z)
  C <- crossprod(D) / r$ve
  j <- ncol(X) + seq_len(ncol(Z))
  C[j, j] <- C[j, j] + solve(r$H) / r$va
  b <- solve(C, crossprod(D, y) / r$ve)
  expect_equal(unname(r$beta), as.numeric(b[1:2]), tolerance = 1e-10)
  expect_equal(unname(r$ebv), as.numeric(b[j, 1]), tolerance = 1e-10)
  expect_equal(unname(r$pev), unname(diag(solve(C))[j]), tolerance = 1e-10)
  expect_equal(r$reliability, 1 - r$pev / (r$va * diag(r$H)))
  expect_gt(max(abs(r$reliability - (1 - r$pev / r$va))), 0.05)
  expect_gt(abs(r$ebv["s1"]), 0.5) # no records

  # Check the optimum in variance-component coordinates, without contrasts.
  K <- Z %*% r$H %*% t(Z)
  V <- r$va * K + diag(r$ve, length(y))
  Vi <- solve(V)
  VX <- Vi %*% X
  T <- crossprod(X, VX)
  P <- Vi - VX %*% solve(T, t(VX))
  Py <- P %*% y
  expect_lt(abs(sum(Py^2) - sum(diag(P))), 1e-5)
  expect_lt(abs(drop(crossprod(Py, K %*% Py)) - sum(P * K)), 1e-5)
  logdet <- function(m) as.numeric(determinant(m)$modulus)
  dev <- (length(y) - ncol(X)) * log(2 * pi) + logdet(V) + logdet(T)
  expect_equal(r$loglik, -0.5 * (dev + drop(crossprod(y, Py))), tolerance = 1e-11)
})

test_that("the reference preserves animal identity and record order under recoding", {
  z <- ss_example()
  ref <- ss_reference(z, TRUE)
  ids <- rev(z$ped$id)
  z$ped <- z$ped[match(ids, z$ped$id), ]
  z$markers <- 2 - z$markers[7:1, 5:1]
  z$data <- z$data[nrow(z$data):1, ]
  z$data$y <- 3 * z$data$y - 2
  recoded <- ss_reference(z, TRUE)
  expect_equal(recoded$H, ref$H[ids, ids], tolerance = 1e-11)
  expect_equal(recoded$ebv, 3 * ref$ebv[ids], tolerance = 1e-6)
  expect_equal(recoded$pev, 9 * ref$pev[ids], tolerance = 1e-6)
  expect_equal(recoded$reliability, ref$reliability[ids], tolerance = 1e-6)
  expect_equal(recoded$fitted, 3 * rev(ref$fitted) - 2, tolerance = 1e-6)
  expect_equal(recoded$loglik, ref$loglik - 21 * log(3), tolerance = 1e-10)
})

test_that("single-step comparisons reject ambiguous identity and invalid inputs", {
  z <- ss_example()
  bad <- z
  rownames(bad$markers)[1] <- "absent"
  expect_error(ss_reference(bad, FALSE), "marker")
  bad <- z
  rownames(bad$markers)[1] <- rownames(z$markers)[2]
  expect_error(ss_reference(bad, FALSE), "marker")
  bad <- z
  bad$group["e"] <- ""
  expect_error(ss_reference(bad, TRUE), "group")
  bad <- z
  bad$Gamma <- NULL
  expect_error(ss_reference(bad, TRUE), "Gamma")
  bad <- z
  bad$blend_weight <- bad$ridge <- 0
  expect_error(ss_reference(bad, FALSE), "ridge")
  bad <- z
  bad$markers[] <- 0
  expect_error(ss_reference(bad, FALSE), "polymorphic")
  bad <- z
  bad$data$x <- 1
  expect_error(ss_reference(bad, FALSE), "rank")
  bad <- z
  bad$ped$sire[1] <- "a"
  expect_error(ss_reference(bad, FALSE), "cycle")
  bad <- z
  bad$data$y <- bad$data$x
  expect_error(ss_reference(bad, FALSE), "unidentified")
  bad <- z
  bad$omega <- -1
  expect_error(ss_reference(bad, TRUE), "omega")
  expect_error(ss_errors(c(a = 1, b = 2), c(a = 1, a = 2), "EBV"), "EBV")
  expect_error(ss_errors(c(a = 1, b = 2), c(a = 1, b = Inf), "EBV"), "EBV")
  expect_error(ss_errors(c(a = 1, b = 2), c(b = 1, a = 2), "EBV"), "EBV")
  expect_equal(ss_errors(c(a = 1, b = 2), c(b = 2, a = 1), "EBV"), 0)
})

test_that("lme4 independently estimates both REML models given H", {
  skip_if_not_installed("lme4")
  z <- ss_example()
  for (mf in c(FALSE, TRUE)) {
    err <- ss_lme4(z, ss_reference(z, mf))
    expect_named(err, c("variance", "logLik", "beta", "EBV", "fitted"))
    expect_lt(max(err), 1e-5)
  }
})

test_that("constructed H, H-Gamma and supplied precisions reproduce independent REML", {
  hs_require_bridge("single-step REML")
  z <- ss_example()
  for (mf in c(FALSE, TRUE)) {
    ref <- ss_reference(z, mf)
    fit <- ss_fit(z, mf)
    target <- if (mf) "metafounder_single_step" else "single_step_construct"
    expect_equal(fit$spec$target, target)
    err <- ss_check(fit, ref)
    expect_named(err, c("variance", "h2", "logLik", "beta", "EBV", "PEV",
                        "reliability", "accuracy", "fitted", "residuals"))
    expect_lt(max(err), 1e-5)
    bad <- fit
    bad$result$breeding_values$id[1:2] <- rev(bad$result$breeding_values$id[1:2])
    expect_error(ss_check(bad, ref), "EBV")
    bad <- fit
    bad$result$predictions$.fitted <- rev(bad$result$predictions$.fitted)
    expect_error(ss_check(bad, ref), "fitted")
    bad <- fit
    bad$result$converged <- FALSE
    expect_error(ss_check(bad, ref), "converge")
    if (mf) {
      expect_equal(gamma_matrix(fit), z$Gamma[2:1, 2:1])
      expect_error(ss_check(fit, ss_reference(z, FALSE)), "variance")
    }
    ids <- rev(rownames(ref$H))
    supplied <- ss_fit(z, mf, solve(ref$H[ids, ids]))
    expect_equal(supplied$spec$target, "single_step")
    expect_true(all(ss_check(supplied, ref) < 1e-5))
  }
})
