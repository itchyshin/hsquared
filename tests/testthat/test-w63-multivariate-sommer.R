for (name in c("multivariate_sommer.R", "multivariate_reml_reference.R")) {
  tool <- system.file("tools", name, package = "hsquared")
  if (!nzchar(tool)) tool <- test_path("..", "..", "inst", "tools", name)
  source(tool, local = TRUE)
}

w63_case <- function() mv_phase4(test_path("fixtures", "phase4_multitrait_parity"))

# Layout of sommer::mmer 4.4.7, with deliberately different orders on
# each axis and traits interleaved rather than grouped in Beta.
w63_sommer <- function(ref) {
  tr <- colnames(ref$G0)
  u <- lapply(tr, function(t) rev(ref$ebv[, t]))
  names(u) <- tr
  list(
    convergence = TRUE,
    sigma = list("u:animal" = ref$G0[2:1, ], "u:units" = ref$R0[, 2:1]),
    Beta = data.frame(
      Trait = factor(rep(tr, 2L)), Effect = factor(rep(c("(Intercept)", "x"), each = 2L)),
      Estimate = c(t(ref$beta))
    ),
    U = list("u:animal" = rev(u))
  )
}

test_that("the full R0 gate checks every effect, trait and animal by key", {
  target <- w63_case()$target
  fit <- w63_sommer(target)
  compare <- function(x) mv_compare(target, mv_sommer_estimates(x, target))
  expect_equal(max(compare(fit)), 0)
  bad <- fit
  bad$sigma[["u:units"]][cbind(1:2, 1:2)] <- 0 # reversed columns
  expect_error(compare(bad), "R0")
  bad <- fit
  bad$Beta$Estimate[4] <- bad$Beta$Estimate[4] + .000101
  expect_error(compare(bad), "beta")
  bad <- fit
  bad$U[["u:animal"]]$trait2 <- bad$U[["u:animal"]]$trait2 + 1
  expect_error(compare(bad), "ebv")
  bad <- fit
  bad$sigma[["u:animal"]][2, 1] <- bad$sigma[["u:animal"]][2, 1] + .1
  expect_error(compare(bad), "G0")
  bad <- target
  bad$h2 <- rev(bad$h2)
  expect_equal(max(mv_compare(bad, mv_sommer_estimates(fit, target))), 0)
  bad$h2[1] <- bad$h2[1] + .0002
  expect_error(mv_compare(bad, mv_sommer_estimates(fit, target)), "h2")
})

test_that("a missing estimate cannot shrink the comparison", {
  target <- w63_case()$target
  fit <- w63_sommer(target)
  get <- function(fit) mv_sommer_estimates(fit, target)
  for (value in list(FALSE, NA, NULL, 1)) {
    bad <- fit
    bad$convergence <- value
    expect_error(get(bad), "converg")
  }
  for (rows in list(1:3, c(1:3, 1), c(1:4, 2))) {
    bad <- fit
    bad$Beta <- bad$Beta[rows, ]
    expect_error(get(bad), "beta")
  }
  bad <- fit
  bad$Beta$Estimate[1] <- NaN
  expect_error(get(bad), "beta")
  bad <- fit
  bad$sigma[["u:units"]] <- NULL
  expect_error(get(bad), "sigma")
  bad <- fit
  colnames(bad$sigma[["u:animal"]]) <- c("trait1", "trait1")
  expect_error(get(bad), "G0")
  bad <- fit
  bad$U[["u:animal"]]$trait1 <- bad$U[["u:animal"]]$trait1[-3]
  expect_error(get(bad), "ebv")
  bad <- fit
  names(bad$U[["u:animal"]]$trait2)[1] <- "not-an-animal"
  expect_error(get(bad), "ebv")
  bad <- fit
  bad$U[["u:animal"]]$trait2[1] <- Inf
  expect_error(get(bad), "ebv")
  bad <- fit
  bad$sigma[["u:animal"]] <- diag(2L)
  expect_error(get(bad), "G0")
})

test_that("a converged but indefinite PE covariance is not comparator evidence", {
  target <- w63_case()$target
  fit <- w63_sommer(target)
  target$P0 <- target$G0
  target$pe <- target$ebv
  target$repeatability <- 2 * diag(target$G0) / diag(2 * target$G0 + target$R0)
  target$h2 <- target$repeatability / 2
  fit$sigma[["u:pe"]] <- target$P0
  fit$U[["u:pe"]] <- fit$U[["u:animal"]]
  check <- function(fit) mv_compare(target, mv_sommer_estimates(fit, target))
  expect_equal(max(check(fit)), 0)
  bad <- fit
  bad$U[["u:pe"]]$trait1[2] <- 1
  expect_error(check(bad), "pe")
  # Measured for seed 20260926 with sommer 4.4.7, NR, tolParConvLL 1e-10.
  # Both diagonal variances are positive. The smaller eigenvalue is -0.047.
  fit$sigma[["u:pe"]][] <- c(.6874366, .5187860, .5187860, .3193921)
  expect_error(check(fit), "P0.*positive semidefinite")
})

test_that("phase 4 constrained R refit agrees with the serialized Julia target", {
  fx <- w63_case()
  # Rebuild A from the pedigree recursion independently of nadiv.
  ped <- fx$ped
  A <- diag(nrow(ped))
  dimnames(A) <- list(ped$id, ped$id)
  for (j in which(!is.na(ped$sire))) {
    parents <- c(ped$sire[j], ped$dam[j])
    before <- seq_len(j - 1L)
    A[j, before] <- A[before, j] <- colMeans(A[parents, before])
    A[j, j] <- 1 + A[parents[1], parents[2]] / 2
  }
  ref <- mv_reml_reference(
    as.matrix(fx$data[c("trait1", "trait2")]),
    cbind(Intercept = 1, x = fx$data$x), fx$data$animal, A
  )
  expect_lt(abs(ref$loglik - fx$target$loglik), 1e-6)
  expect_lte(max(mv_compare(fx$target, ref)), 1e-4)
})

test_that("rank-one PE is allowed but the residual covariance must be nonsingular", {
  traits <- c("y1", "y2")
  x <- matrix(2, 2L, 2L, dimnames = list(traits, traits))
  expect_error(mv_cov(x, traits, "R0"), "positive definite")
  expect_equal(mv_cov(x, traits, "P0"), x)
  x[] <- c(1e16, 1.01e8, 1.01e8, 1)
  expect_error(mv_cov(x, traits, "P0"), "positive semidefinite")
})

test_that("the repeatability adapter requires Julia's full labelled result", {
  ids <- c("a", "b")
  tr <- c("y1", "y2")
  G <- diag(c(1, 2))
  dimnames(G) <- list(tr, tr)
  effects <- data.frame(id = rep(ids, 2), trait = rep(tr, each = 2), value = 1:4)
  z <- list(
    converged = TRUE, diagnostics = list(target = "multivariate_repeatability_reml"),
    genetic_covariance = G, permanent_covariance = G / 2, residual_covariance = G * 2,
    fixed_effects = data.frame(term = "(Intercept)", trait = rev(tr), estimate = 2:1),
    heritability = data.frame(trait = tr, estimate = 1:2 / 7),
    repeatability = data.frame(trait = rev(tr), estimate = 4:3 / 7),
    breeding_values = effects, permanent_effects = effects[4:1, ], loglik = -40
  )
  out <- mv_pe_target(z, ids)
  expect_identical(colnames(out$pe), tr)
  expect_equal(c(out$beta), 1:2)
  expect_equal(c(out$pe), 1:4)
  expect_equal(out$repeatability[["y1"]], 3 / 7)
  for (method in list("multivariate_reml", NULL)) {
    bad <- z
    bad$diagnostics$target <- method
    expect_error(mv_pe_target(bad, ids), "repeatability estimator")
  }
  bad <- z
  bad$converged <- FALSE
  expect_error(mv_pe_target(bad, ids), "converge")
  bad <- z
  bad$permanent_effects[1, ] <- bad$permanent_effects[2, ]
  expect_error(mv_pe_target(bad, ids), "pe ")
  bad <- z
  bad$repeatability$trait <- c("y1", "y1")
  expect_error(mv_pe_target(bad, ids), "repeatability ")
  bad <- z
  bad$loglik <- c(-40, -39)
  expect_error(mv_pe_target(bad, ids), "loglik")
})
