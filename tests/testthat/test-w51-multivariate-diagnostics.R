# Observe the coordinates passed to base graphics as well as drawing the plot.
w51_draw <- function(fit, ...) {
  grDevices::pdf(NULL)
  on.exit(grDevices::dev.off())
  draw <- hsquared:::hs_do_graphics_plot
  panel <- NULL
  testthat::local_mocked_bindings(
    hs_do_graphics_plot = function(defaults, ...) {
      panel <<- utils::modifyList(defaults, list(...))
      draw(defaults, ...)
    },
    .package = "hsquared"
  )
  out <- withVisible(plot(fit, ...))
  expect_false(out$visible)
  expect_identical(out$value, fit)
  panel
}

# Repeated records, one unobserved parent, unequal units, reversed terms and
# effects, and different missing responses. Each trait has three observations.
w51_fit <- function(permanent = TRUE) {
  traits <- c("weight", "height")
  ids <- c("sire", "b", "a")
  records <- c("a", "b", "b", "a")
  payload <- list(
    family = "gaussian",
    Y = cbind(c(8, 6, NA, 3), c(NA, 101, 102, 108)),
    X = cbind(1, c(2, 0, 1, -1)),
    Z = Matrix::sparseMatrix(
      i = 1:4, j = match(records, ids), x = 1,
      dims = c(4, 3), dimnames = list(NULL, ids)
    ),
    ids = ids,
    metadata = list(
      fixed_colnames = c("(Intercept)", "x"),
      trait_names = traits, observed_ids = records
    )
  )
  result <- list(
    converged = TRUE,
    variance_components = data.frame(
      component = rep(c("genetic", "residual"), each = 2),
      trait = traits, estimate = c(2, 30, 1, 15)
    ),
    fixed_effects = data.frame(
      term = c("x", "(Intercept)", "(Intercept)", "x"),
      trait = rep(traits, each = 2), estimate = c(2, 4, 100, -3)
    ),
    breeding_values = data.frame(
      id = c("a", "a", "b", "b", "sire", "sire"),
      trait = traits, value = c(1, 5, -1, 2, 7, 12)
    )
  )
  if (permanent) {
    result$permanent_effects <- data.frame(
      id = rep(ids, 2), trait = rep(rev(traits), each = 3),
      value = c(0, 1, -2, 0, 0.5, -0.5)
    )
    result$permanent_covariance <- diag(c(0.3, 2))
    result$variance_components$component[1:2] <- "animal"
    result$variance_components <- rbind(
      result$variance_components,
      data.frame(component = "permanent", trait = traits, estimate = c(0.3, 2))
    )
  }
  target <- if (permanent) "multivariate_repeatability" else "multivariate"
  hsquared:::hs_new_fit(
    spec = list(method = "REML", family = list(family = "gaussian"), target = target),
    payload = payload, result = result
  )
}

test_that("variance plots identify the component and trait without reusing SEs", {
  fit <- w51_fit(FALSE)
  vc <- hsquared:::hs_plot_variance_data(fit)
  expect_equal(vc$label, c(
    "genetic\nweight", "genetic\nheight", "residual\nweight", "residual\nheight"
  ))
  expect_equal(w51_draw(fit)$y, c(2, 30, 1, 15))
  expect_equal(w51_draw(fit, trait = "height")$y, c(30, 15))
  expect_equal(w51_draw(w51_fit(), trait = "weight")$y, c(2, 1, 0.3))
  fit$result$variance_component_se <- data.frame(
    component = c("genetic", "residual"), se = c(8, 6)
  )
  # A component alone cannot identify the trait. No fabricated whiskers.
  expect_equal(w51_draw(fit, trait = "weight")$ylim, c(0, 2))
  expect_match(w51_draw(fit, trait = "height")$main, "height")
})

test_that("residuals use the selected records, named terms and both conditional effects", {
  fit <- w51_fit()
  weight <- w51_draw(fit, "residuals", trait = "weight", pch = 2, main = "test")
  expect_identical(weight$main, "test")
  expect_equal(weight$pch, 2)
  expect_equal(weight$x, c(8.5, 3.5, 2.5))
  expect_equal(weight$y, c(-0.5, 2.5, 0.5))
  height <- w51_draw(fit, "residuals", trait = "height")
  expect_equal(height$x, c(103, 100, 106))
  expect_equal(height$y, c(-2, 2, 2))
  expect_match(height$main, "height")

  no_pe <- w51_draw(w51_fit(FALSE), "residuals", trait = "height")
  expect_equal(no_pe$x, c(102, 99, 108))
  expect_equal(no_pe$y, c(-1, 3, 0))
  expect_error(stats::fitted(fit), "univariate-only")
  expect_error(stats::residuals(fit), "univariate-only")
})

test_that("multivariate plots reject ambiguous requests and incomplete fits", {
  fit <- w51_fit()
  expect_error(plot(fit, "residuals"), "trait.*weight.*height")
  for (bad in list(1, NA_character_, "", "wei", c("weight", "height"))) {
    expect_error(plot(fit, trait = bad), "trait")
    expect_error(plot(fit, "residuals", trait = bad), "trait")
  }
  draw <- function(x) plot(x, "residuals", trait = "height")
  bad <- fit
  bad$result$permanent_effects <- NULL
  expect_error(draw(bad), "permanent")
  bad <- fit
  bad$result$breeding_values$id[2] <- "b"
  expect_error(draw(bad), "breeding")
  bad <- fit
  bad$result$fixed_effects$term[4] <- "wrong"
  expect_error(draw(bad), "fixed")
  bad <- fit
  bad$payload$Y[, 2] <- NA_real_
  expect_error(draw(bad), "observed")
  bad <- fit
  bad$payload$X <- bad$payload$X[1:2, ]
  expect_error(draw(bad), "design")
  bad <- fit
  bad$result$converged <- FALSE
  expect_error(draw(bad), "converg")
  bad <- fit
  bad$spec$target <- "genetic_gllvm"
  expect_error(draw(bad), "Gaussian")
  uni <- hsquared:::hs_new_fit(
    spec = list(method = "REML", family = list(family = "gaussian")),
    payload = list(y = 1:3),
    result = list(predictions = data.frame(.fitted = 1:3))
  )
  expect_error(plot(uni, "residuals", trait = "weight"), "trait")
})

test_that("diagnostics guard the response and design axes and finite differences", {
  fit <- w51_fit()
  draw <- function(x) w51_draw(x, "residuals", trait = "weight")
  colnames(fit$payload$X) <- fit$payload$metadata$fixed_colnames
  colnames(fit$payload$Y) <- fit$payload$metadata$trait_names
  fit$payload$Z <- fit$payload$Z[, c(3, 1, 2)]
  expect_equal(draw(fit)$y, c(-0.5, 2.5, 0.5))
  for (field in c("X", "Y")) {
    bad <- fit
    bad$payload[[field]] <- bad$payload[[field]][, 2:1]
    expect_error(draw(bad), "design")
  }
  bad <- fit
  bad$payload$metadata$trait_names[2] <- NA_character_
  expect_error(draw(bad), "trait")
  bad <- fit
  bad$payload$Y[1, 1] <- -1e308
  bad$result$fixed_effects$estimate[2] <- 1e308
  expect_error(draw(bad), "finite")
  # With no fixed terms the conditional fit consists entirely of BLUPs.
  fit$payload$X <- matrix(numeric(), 4L, 0L)
  fit$payload$metadata$fixed_colnames <- character()
  fit$result$fixed_effects <- NULL
  expect_equal(draw(fit)$x, c(0.5, -0.5, 0.5))
})

# The fixture pedigree has founders followed by offspring with both parents
# known. Tabulate A directly, including diagonals for the inbred offspring.
w51_relationship <- function(ped) {
  A <- diag(nrow(ped))
  dimnames(A) <- list(ped$id, ped$id)
  for (i in which(!is.na(ped$sire))) {
    s <- ped$sire[i]
    d <- ped$dam[i]
    before <- seq_len(i - 1L)
    A[i, before] <- A[before, i] <- (A[s, before] + A[d, before]) / 2
    A[i, i] <- 1 + A[s, d] / 2
  }
  A
}

# Independent marginal GLS at the fitted covariance matrices. Construct all
# designs from the input records. Do not use the bridge's X, Z, beta or BLUPs.
# Within-record R and within-individual P have different incidence matrices.
w51_marginal <- function(dat, ped, traits, G, R, P = NULL) {
  A <- w51_relationship(ped)
  Y <- as.matrix(dat[traits])
  keep <- !is.na(as.vector(Y))
  y <- as.vector(Y)[keep]
  X <- kronecker(diag(length(traits)), cbind(1, dat$x))[keep, , drop = FALSE]
  Z <- diag(nrow(A))[match(dat$animal, ped$id), , drop = FALSE]
  U <- kronecker(G, A %*% t(Z))[, keep, drop = FALSE]
  E <- kronecker(R, diag(nrow(dat)))[keep, keep]
  V <- E + kronecker(G, A[dat$animal, dat$animal])[keep, keep]
  if (!is.null(P)) {
    V <- V + kronecker(P, tcrossprod(Z))[keep, keep]
  }
  ViX <- solve(V, X)
  info <- crossprod(X, ViX)
  beta <- solve(info, crossprod(ViX, y))
  marginal <- y - X %*% beta
  w <- solve(V, marginal)
  # Conditional residual = Cov(e, y) V^{-1} (y - X beta).
  e <- Y
  e[!is.na(Y)] <- E %*% w
  logdet <- function(M) 2 * sum(log(diag(chol(M))))
  ll <- -0.5 * ((length(y) - ncol(X)) * log(2 * pi) +
    logdet(V) + logdet(info) + drop(crossprod(marginal, w)))
  list(
    beta = as.numeric(beta), ebv = as.numeric(U %*% w),
    pe = if (!is.null(P)) as.numeric(kronecker(P, t(Z))[, keep] %*% w),
    residuals = e, fitted = Y - e, loglik = ll
  )
}

test_that("live Julia diagnostics match marginal GLS for incomplete repeated records", {
  hs_require_bridge("W51 multivariate diagnostics")
  fixture <- function(file) {
    utils::read.csv(testthat::test_path("fixtures", "phase4_multitrait_parity", file))
  }
  ped <- fixture("pedigree.csv")
  names(ped)[1] <- "id"
  ped$sire[ped$sire == "0"] <- NA
  ped$dam[ped$dam == "0"] <- NA
  dat <- fixture("phenotypes.csv")
  dat$trait2[c(3, 4, 20)] <- NA_real_
  # Interleave animals and reverse trait order to catch positional joins.
  dat <- dat[order(dat$x, dat$animal), ]
  traits <- c("trait2", "trait1")
  for (pe in c(FALSE, TRUE)) {
    form <- if (pe) {
      cbind(trait2, trait1) ~ x + animal(1 | animal, pedigree = ped) + permanent(1 | animal)
    } else {
      cbind(trait2, trait1) ~ x + animal(1 | animal, pedigree = ped)
    }
    fit_model <- function() {
      hsquared(form, data = dat, control = hs_control(
        engine = "julia", engine_control = list(iterations = 2000L)
      ))
    }
    if (pe) {
      fit <- fit_model()
    } else {
      expect_warning(fit <- fit_model(), "ABSORB")
    }
    expect_true(fit$result$converged)
    G <- genetic_covariance(fit)
    R <- residual_covariance(fit)
    P <- if (pe) fit$result$permanent_covariance
    expect_identical(colnames(G), traits)
    expect_identical(colnames(R), traits)
    ref <- w51_marginal(dat, ped, traits, G, R, P)
    expect_lt(abs(as.numeric(stats::logLik(fit)) - ref$loglik), 1e-8)
    beta <- fixef(fit)
    expect_identical(beta$trait, rep(traits, each = 2))
    expect_identical(beta$term, rep(c("(Intercept)", "x"), 2))
    expect_lt(max(abs(beta$estimate - ref$beta)), 1e-9)
    ebv <- breeding_values(fit)
    expect_identical(ebv$id, rep(ped$id, 2))
    expect_identical(ebv$trait, rep(traits, each = nrow(ped)))
    expect_lt(max(abs(ebv$value - ref$ebv)), 1e-9)
    if (pe) {
      env <- permanent_effects(fit)
      expect_identical(env$id, ebv$id)
      expect_identical(env$trait, ebv$trait)
      expect_lt(max(abs(env$value - ref$pe)), 1e-9)
      expect_gt(max(abs(ref$pe)), 0.01)
    }
    for (tr in traits) {
      var <- w51_draw(fit, trait = tr)
      expect_equal(var$y, c(G[tr, tr], if (pe) P[tr, tr], R[tr, tr]))
      panel <- w51_draw(fit, "residuals", trait = tr)
      obs <- !is.na(dat[[tr]])
      expect_length(panel$x, sum(obs))
      expect_lt(max(abs(panel$x - ref$fitted[obs, tr])), 1e-9)
      expect_lt(max(abs(panel$y - ref$residuals[obs, tr])), 1e-9)
    }
  }
})
