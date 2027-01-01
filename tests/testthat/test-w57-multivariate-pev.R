# This is an installed, opt-in calculation. Exercise it as a user would.
w57_enrich <- function(...) {
  path <- system.file("tools", "multivariate_pev.R", package = "hsquared",
                      mustWork = TRUE)
  helper <- new.env(parent = baseenv())
  sys.source(path, envir = helper)
  helper$with_multivariate_pev(...)
}

# An independent reference in *record-major* order. Solve the bordered BLUP
# equations with an unknown mean for each trait, keeping only observed cells.
# D = Cov(u, y). The reduction in prediction variance is diag(D P D').
w57_reference <- function(fit, A) {
  p <- fit$payload
  G <- fit$result$genetic_covariance
  R <- fit$result$residual_covariance
  E <- fit$result$permanent_covariance
  i <- match(p$metadata$observed_ids, p$ids)
  n <- nrow(p$Y)
  k <- ncol(p$Y)
  V <- kronecker(A[i, i], G) + kronecker(diag(n), R)
  if (!is.null(E)) V <- V + kronecker(outer(i, i, "=="), E)
  y <- as.vector(t(p$Y))
  keep <- !is.na(y)
  X <- kronecker(p$X, diag(k))[keep, , drop = FALSE]
  D <- kronecker(A[, i], G)[, keep, drop = FALSE]
  H <- rbind(cbind(V[keep, keep], X), cbind(t(X), matrix(0, ncol(X), ncol(X))))
  rhs <- cbind(y[keep], t(D))
  sol <- solve(H, rbind(rhs, matrix(0, ncol(X), ncol(rhs))))
  out <- D %*% sol[seq_len(sum(keep)), , drop = FALSE]
  prior <- as.vector(outer(diag(G), diag(A)))
  gain <- diag(out[, -1L])
  data.frame(
    id = rep(p$ids, each = k),
    trait = rep(p$metadata$trait_names, length(p$ids)),
    value = out[, 1L],
    pev = prior - gain,
    reliability = gain / prior
  )
}

w57_A <- function() {
  # d is the offspring of a and a's daughter c. e has no records or relatives.
  matrix(c(
    1,   0,    .5, .75, 0,
    0,   1,    .5, .25, 0,
    .5,  .5,   1,  .75, 0,
    .75, .25, .75, 1.25, 0,
    0,   0,    0,    0, 1
  ), 5, dimnames = list(letters[1:5], letters[1:5]))
}

w57_small <- function(permanent = FALSE) {
  ped <- data.frame(
    id = letters[1:5], sire = c(NA, NA, "a", "a", NA),
    dam = c(NA, NA, "b", "c", NA)
  )
  dat <- data.frame(
    id = rep(c("d", "c", "b"), 3), x = c(2, 5, 1, 7, 1, 4, 0, 8, 2),
    wt = c(NA, 4, 2, 6, 2, 5, 8, 9, 8), ht = c(4, 2, NA, 8, 4, 9, 10, 7, 2)
  )
  f <- if (permanent) {
    cbind(wt, ht) ~ x + animal(1 | id, pedigree = ped) + permanent(1 | id)
  } else {
    cbind(wt, ht) ~ x + animal(1 | id, pedigree = ped)
  }
  spec <- hsquared:::hs_build_model_spec(f, dat, stats::gaussian(), TRUE)
  spec$target <- if (permanent) "multivariate_repeatability" else "multivariate"
  p <- hsquared:::hs_build_bridge_payload(spec)
  cov2 <- function(a, b, c) {
    nm <- p$metadata$trait_names
    matrix(c(a, b, b, c), 2, dimnames = list(nm, nm))
  }
  result <- list(
    converged = TRUE, genetic_covariance = cov2(1.6, -.45, .8),
    residual_covariance = cov2(2, .35, 1.1),
    permanent_covariance = if (permanent) cov2(.5, .15, .3)
  )
  fit <- hsquared:::hs_new_fit(spec = spec, payload = p, result = result)
  ref <- w57_reference(fit, w57_A()[p$ids, p$ids])
  # Reorder both animals and traits relative to the bridge.
  fit$result$breeding_values <- ref[rev(seq_len(nrow(ref))), c("id", "trait", "value")]
  fit
}

w57_check <- function(fit, A) {
  ref <- w57_reference(fit, A)
  updated <- w57_enrich(fit)
  bv <- breeding_values(fit)
  idx <- match(paste(bv$id, bv$trait), paste(ref$id, ref$trait))
  pev <- prediction_error_variance(updated)
  rel <- reliability(updated)
  acc <- accuracy(updated)
  expect_identical(pev[c("id", "trait")], bv[c("id", "trait")])
  expect_identical(rel[c("id", "trait")], bv[c("id", "trait")])
  expect_identical(acc[c("id", "trait")], bv[c("id", "trait")])
  expect_lt(max(abs(bv$value - ref$value[idx])), 1e-8)
  expect_lt(max(abs(pev$value - ref$pev[idx])), 1e-10)
  expect_lt(max(abs(rel$value - ref$reliability[idx])), 1e-10)
  expect_equal(acc$value^2, rel$value, tolerance = 1e-13)
  expect_identical(breeding_values(updated), bv)
  expect_null(fit$result$prediction_error_variance)
  expect_null(fit$result$reliability)
  updated
}

test_that("trait-specific PEV accounts for fixed effects, missing records and kinship", {
  for (pe in c(FALSE, TRUE)) {
    fit <- w57_small(pe)
    updated <- w57_check(fit, w57_A())
    rel <- reliability(updated)
    pev <- prediction_error_variance(updated)
    expect_true(all(rel$value[rel$id == "a"] > 0))
    expect_lt(max(rel$value[rel$id == "e"]), 1e-26)
    expect_equal(pev$value[pev$id == "e"], c(.8, 1.6))
    d <- rel$id == "d"
    expect_equal(pev$value[d] / (1 - rel$value[d]), 1.25 * c(.8, 1.6))
  }
})

w57_phase4 <- function() {
  read <- function(file) {
    utils::read.csv(testthat::test_path("fixtures", "phase4_multitrait_parity", file))
  }
  ped <- read("pedigree.csv")
  names(ped)[1L] <- "id"
  ped$sire[ped$sire == "0"] <- NA
  ped$dam[ped$dam == "0"] <- NA
  # All nonfounders here have two non-inbred parents. Reconstruct A with
  # Mendelian sampling variances, independently of the helper's recursion.
  Tinv <- diag(nrow(ped))
  for (parent in list(ped$sire, ped$dam)) {
    j <- which(!is.na(parent))
    Tinv[cbind(j, match(parent[j], ped$id))] <- -.5
  }
  Tmat <- solve(Tinv)
  A <- Tmat %*% diag(ifelse(is.na(ped$sire), 1, .5)) %*% t(Tmat)
  dimnames(A) <- list(ped$id, ped$id)
  list(data = read("phenotypes.csv"), ped = ped, A = A, read = read)
}

test_that("stored HSquared.jl predictions agree with the full masked BLUP system", {
  fx <- w57_phase4()
  spec <- hsquared:::hs_build_model_spec(
    cbind(trait1, trait2) ~ x + animal(1 | animal, pedigree = fx$ped),
    fx$data, stats::gaussian(), TRUE
  )
  spec$target <- "multivariate"
  p <- hsquared:::hs_build_bridge_payload(spec)
  covariance <- function(path) {
    x <- fx$read(path)
    m <- as.matrix(x[-1L])
    rownames(m) <- x[[1L]]
    m
  }
  ebv <- fx$read("expected_ebv.csv")
  result <- list(
    converged = TRUE,
    genetic_covariance = covariance("expected_genetic_covariance.csv"),
    residual_covariance = covariance("expected_residual_covariance.csv"),
    breeding_values = data.frame(
      id = rep(ebv$animal, 2),
      trait = rep(names(ebv)[-1L], each = nrow(ebv)),
      value = c(ebv$trait1, ebv$trait2)
    )
  )
  fit <- hsquared:::hs_new_fit(spec = spec, payload = p, result = result)
  w57_check(fit, fx$A[p$ids, p$ids])
})

test_that("live Julia multivariate fits retain their EBVs and inference boundaries", {
  hs_require_bridge("Wave 57 multivariate prediction errors")
  fx <- w57_phase4()
  dat <- fx$data
  dat$trait2[c(3, 4, 20)] <- NA_real_
  for (pe in c(FALSE, TRUE)) {
    f <- if (pe) {
      cbind(trait1, trait2) ~ x + animal(1 | animal, pedigree = fx$ped) +
        permanent(1 | animal)
    } else {
      cbind(trait1, trait2) ~ x + animal(1 | animal, pedigree = fx$ped)
    }
    fit_model <- function() {
      hsquared(
        f, data = dat,
        control = hs_control(
          engine = "julia", engine_control = list(iterations = 2000L)
        )
      )
    }
    if (pe) {
      fit <- fit_model()
    } else {
      expect_warning(fit <- fit_model(), "repeated records per individual")
    }
    expect_true(fit$result$converged)
    ids <- fit$payload$ids
    updated <- w57_check(fit, fx$A[ids, ids])
    expect_identical(stats::logLik(updated), stats::logLik(fit))
    expect_identical(fit_diagnostics(updated), fit_diagnostics(fit))
    expect_error(stats::vcov(updated))
    expect_error(stats::confint(updated))
    expect_error(stats::anova(updated))
    expect_error(stats::profile(updated))
  }
})

test_that("reordering and changing units preserve the animal and trait keys", {
  original <- w57_small(TRUE)
  out <- w57_enrich(original)
  fit <- original
  p <- fit$payload
  at <- rev(seq_len(nrow(p$Y)))
  s <- c(ht = 1e-55, wt = 1e55)
  p$Y <- sweep(p$Y[at, 2:1], 2L, s, "*")
  p$metadata$trait_names <- names(s)
  p$metadata$observed_ids <- p$metadata$observed_ids[at]
  p$metadata$observed_id_index <- p$metadata$observed_id_index[at]
  p$X <- p$X[at, , drop = FALSE]
  p$Z <- p$Z[at, , drop = FALSE]
  for (j in 1:2) p$random_effects[[j]]$Z <- p$Z
  p$random_effects[[2L]]$ids <- unique(p$metadata$observed_ids)
  fit$payload <- p
  for (field in c("genetic_covariance", "permanent_covariance", "residual_covariance")) {
    fit$result[[field]] <- fit$result[[field]][2:1, 2:1] * outer(s, s)
  }
  scale <- unname(s[fit$result$breeding_values$trait])
  fit$result$breeding_values$value <- fit$result$breeding_values$value * scale
  updated <- w57_enrich(fit)
  expect_equal(reliability(updated), reliability(out), tolerance = 1e-12)
  expect_equal(
    prediction_error_variance(updated)$value / scale^2,
    prediction_error_variance(out)$value,
    tolerance = 1e-12
  )
})

test_that("rank-one genetic and permanent covariances need no inverse or jitter", {
  fit <- w57_small(TRUE)
  u <- c(wt = 2, ht = -.3)
  fit$result$genetic_covariance <- outer(u, u)
  fit$result$permanent_covariance <- diag(c(0, 1)) * outer(u, u)
  ref <- w57_reference(fit, w57_A())
  fit$result$breeding_values <- ref[c("id", "trait", "value")]
  updated <- w57_check(fit, w57_A())
  rel <- reliability(updated)
  expect_equal(rel$value[rel$trait == "wt"], rel$value[rel$trait == "ht"])
})

test_that("separate sums of squares retain very small prediction variances and gains", {
  fit <- w57_small()
  # Independent, unrelated records. Known mean, no fixed effects. Each
  # observed reliability is G/(G + R), with PEV G R/(G + R).
  p <- fit$payload
  p$X <- matrix(numeric(), 5L, 0L)
  p$Y <- matrix(seq_len(10), 5L)
  p$pedigree$sire_index[] <- p$pedigree$dam_index[] <- 0L
  p$pedigree$sire[] <- p$pedigree$dam[] <- NA
  p$random_effects[[1L]]$pedigree <- p$pedigree
  p$metadata$observed_ids <- p$ids
  p$metadata$observed_id_index <- seq_along(p$ids)
  p$Z <- diag(5)
  colnames(p$Z) <- p$ids
  p$random_effects[[1L]]$Z <- p$Z
  fit$payload <- p
  g <- c(1, 1e-18)
  r <- rev(g)
  fit$result$genetic_covariance[] <- diag(g)
  fit$result$residual_covariance[] <- diag(r)
  fit$result$breeding_values <- data.frame(
    id = rep(p$ids, 2), trait = rep(c("wt", "ht"), each = 5),
    value = as.vector(sweep(p$Y, 2L, g / (g + r), "*"))
  )
  updated <- w57_enrich(fit)
  expect_lt(max(abs(prediction_error_variance(updated)$value / 1e-18 - 1)), 1e-6)
  expect_lt(max(abs(reliability(updated)$value / rep(g, each = 5) - 1)), 1e-6)
})

test_that("inconsistent fits fail before attaching plausible uncertainty", {
  original <- w57_small()
  expect_error(w57_enrich(list()), "hsquared_fit")
  expect_error(w57_enrich(original, max_dense_cells = 20), "max_dense_cells")
  expect_error(w57_enrich(w57_enrich(original)), "already contains")
  fit <- original
  fit$result$converged <- FALSE
  expect_error(w57_enrich(fit), "converged")
  fit <- original
  fit$payload$relationship_source <- "genomic"
  expect_error(w57_enrich(fit), "pedigree")
  fit <- original
  fit$result$breeding_values$value[2] <- 9
  expect_error(w57_enrich(fit), "disagree")
  fit <- original
  fit$result$breeding_values[1, ] <- fit$result$breeding_values[2, ]
  expect_error(w57_enrich(fit), "per animal and trait")
  fit <- original
  fit$payload$pedigree$dam_index[2] <- 3
  expect_error(w57_enrich(fit), "parent indices")
  fit <- original
  fit$payload$metadata$observed_ids[1] <- "a"
  expect_error(w57_enrich(fit), "incidence")
  fit <- w57_small(TRUE)
  fit$payload$random_effects[[2]]$Z <- fit$payload$Z[, 5:1]
  expect_error(w57_enrich(fit), "incidence")
  fit <- original
  fit$payload$X[, 2L] <- 1
  expect_error(w57_enrich(fit), "Rank-deficient")
  fit <- original
  fit$result$genetic_covariance[1, 1] <- 0
  expect_error(w57_enrich(fit), "genetic covariance")
  fit <- original
  colnames(fit$result$residual_covariance) <- c("ht", "wt")
  expect_error(w57_enrich(fit), "trait labels")
  fit <- original
  fit$result$genetic_covariance[1, 2] <- 1
  expect_error(w57_enrich(fit), "Asymmetric")
  fit <- original
  fit$result$genetic_covariance[c(2, 3)] <- 2
  expect_error(w57_enrich(fit), "Indefinite")
})

test_that("redundant pedigree, block and covariance fields agree even for zero EBVs", {
  fit <- w57_small(TRUE)
  # A fit with zero responses cannot reveal stale labels by its EBVs.
  fit$payload$Y[] <- 0
  fit$result$breeding_values$value[] <- 0
  expect_s3_class(w57_enrich(fit), "hsquared_fit")

  bad <- fit
  bad$payload$pedigree$sire_index[3] <- 0L
  bad$payload$random_effects[[1L]]$pedigree <- bad$payload$pedigree
  expect_error(w57_enrich(bad), "parent indices")
  bad <- fit
  bad$payload$pedigree$sire_index <- 0L
  expect_error(w57_enrich(bad), "parent indices")
  bad <- fit
  bad$payload$random_effects[[1L]]$ids <- rev(fit$payload$ids)
  expect_error(w57_enrich(bad), "animal incidence")
  bad <- fit
  bad$payload$random_effects[[2L]]$ids <- rev(fit$payload$ids)
  expect_error(w57_enrich(bad), "animal incidence")
  bad <- fit
  bad$payload$random_effects[[1L]]$type <- "iid"
  expect_error(w57_enrich(bad), "animal incidence")
  bad <- fit
  bad$result$permanent_covariance[] <- c(0, 1e-7, 1e-7, 1)
  expect_error(w57_enrich(bad), "zero variance")
})

test_that("three traits borrow information across a missing trait and a single parent", {
  fit <- w57_small()
  p <- fit$payload
  # d now has one known parent (a), so A[d,d] = 1 and A[c,d] = 1/4.
  p$pedigree$dam_index[4] <- 0L
  p$pedigree$dam[4] <- NA
  p$random_effects[[1L]]$pedigree <- p$pedigree
  A <- w57_A()
  A[4, ] <- A[, 4] <- c(.5, 0, .25, 1, 0)
  p$Y <- cbind(p$Y, c(NA, 2, 5, NA, 8, 4, NA, 7, 3))
  traits <- c("wt", "ht", "age")
  p$metadata$trait_names <- traits
  fit$payload <- p
  fit$result$genetic_covariance <- matrix(
    c(1, -.2, .5, -.2, 2, .3, .5, .3, 1.5), 3, dimnames = list(traits, traits)
  )
  fit$result$residual_covariance <- matrix(
    c(.7, .1, .2, .1, 1.1, 0, .2, 0, .6), 3, dimnames = list(traits, traits)
  )
  ref <- w57_reference(fit, A)
  fit$result$breeding_values <- ref[c("id", "trait", "value")]
  rel <- reliability(w57_check(fit, A))
  expect_gt(rel$value[rel$id == "d" & rel$trait == "age"], 0)
})
