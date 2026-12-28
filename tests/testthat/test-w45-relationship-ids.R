# Issue #6. The record-to-animal map must be independent of how R prints IDs.
w45_spec <- function(formula, data) {
  hs_build_model_spec(formula, data, family = stats::gaussian(), REML = TRUE)
}

w45_bundle <- function() {
  # Offspring before parents, repeated records and only two genotyped animals.
  ped <- data.frame(
    id = c(300000L, 100000L, 200000L),
    sire = c(100000L, NA, NA),
    dam = c(200000L, NA, NA)
  )
  dat <- data.frame(
    tag = c(300000, 100000, 200000, 300000, 200000),
    y = c(2, 4, 1, 7, 6),
    z = c(4, NA, 2, 1, 5)
  )
  geno <- data.frame(tag = c(300000, 100000), m1 = c(2, 0), m2 = c(0, 1))
  hs_data(dat, pedigree = ped, genotypes = geno, id = "tag")
}

test_that("display precision cannot collapse distinct numeric animal IDs", {
  withr::local_options(list(digits = 3, scipen = -9, OutDec = ","))
  ids <- c(1.23456789, 1.23456788, 0.00001, 100000, NA_real_)
  keys <- c("1.23456789", "1.23456788", "0.00001", "100000", NA_character_)
  expect_identical(hs_as_id_character(ids), keys)
  expect_identical(hs_as_id_character(c(100000L, NA_integer_)), keys[4:5])
  expect_identical(hs_as_id_character(c(-0, 100000, NA_real_)), c("0", keys[4:5]))
  close <- c(1, 1 + .Machine$double.eps, 1.1, 1.1 + .Machine$double.eps)
  expect_identical(as.numeric(hs_as_id_character(close)), close)
  ped <- data.frame(id = ids[1:4], sire = NA, dam = NA)
  dat <- data.frame(id = keys[c(2, 1, 3, 2)], y = 1:4)
  preview <- model_spec(y ~ animal(1 | id, pedigree = ped), data = dat)
  expect_identical(preview$animal$observed_id_index, c(2L, 1L, 3L, 2L))
})

test_that("annotation and environment keys join the same way as animal IDs", {
  withr::local_options(list(scipen = 0))
  tags <- c("a", "b")
  labels <- c("100000", "200000")
  bundle <- hs_data(
    data.frame(id = tags, site = c(100000, 200000)),
    expression = matrix(1:4, 2, dimnames = list(tags, labels)),
    annotation = data.frame(feature = c(200000, 100000)),
    annotation_id = "feature",
    environment = data.frame(site = rev(labels)),
    environment_id = "site"
  )
  expect_length(bundle$annotation_spec$expression_without_annotation, 0L)
  expect_length(bundle$environment_spec$phenotypes_without_environment, 0L)
})

test_that("supplied relationships select the correct rows even with lookalike IDs", {
  withr::local_options(list(scipen = 0))
  # Both spellings really exist, so a wrong join silently changes Z K Z'.
  ids <- c("1e+05", "200000", "100000", "2e+05", "0100000")
  K <- diag(seq_along(ids)) + 0.25
  dimnames(K) <- list(ids, ids)
  Q <- solve(K)
  markers <- matrix(
    c(0, 1, 2, 2, 0, 1, 2, 0, 1, 2), 5, dimnames = list(ids, NULL)
  )
  dat <- data.frame(y = 1:4, id = c(100000, 200000, 200000, 100000))
  j <- c(3L, 2L, 2L, 3L)
  for (f in list(
    y ~ genomic(1 | id, Ginv = Q),
    y ~ single_step(1 | id, Hinv = Q),
    y ~ relmat(1 | id, K = K),
    y ~ precision(1 | id, Q = Q),
    y ~ genomic(1 | id, markers = markers)
  )) {
    p <- hs_build_bridge_payload(w45_spec(f, dat))
    expect_identical(p$ids, ids)
    expect_identical(p$metadata$observed_id_index, j)
    expect_identical(p$metadata$observed_ids, ids[j])
    Z <- unname(as.matrix(p$Z))
    expect_equal(Z, diag(5)[j, ])
    if (is.null(p$markers)) {
      expect_equal(Z %*% solve(p$Ginv) %*% t(Z), unname(K[j, j]))
    } else {
      expect_equal(Z %*% p$markers, unname(markers[j, ]))
    }
  }
  dat$id <- factor(ids[c(1, 3, 4, 5)])
  p <- hs_build_bridge_payload(w45_spec(y ~ genomic(1 | id, Ginv = Q), dat))
  expect_identical(p$metadata$observed_id_index, c(1L, 3L, 4L, 5L))
  dat$id <- c(100000, 200000, 400000, 100000)
  expect_error(w45_spec(y ~ precision(1 | id, Q = Q), dat), "400000")
})

test_that("single-step genotypes and metafounders follow normalized pedigree order", {
  withr::local_options(list(scipen = 0))
  bundle <- w45_bundle()
  groups <- data.frame(
    id = c(200000, 300000, 100000),
    group = c(500000, 400000, 400000)
  )
  Gamma <- diag(c(0.2, 0.4))
  dimnames(Gamma) <- list(c("400000", "500000"), c("400000", "500000"))
  ids <- c("100000", "200000", "300000")
  j <- c(3L, 1L, 2L, 3L, 2L)
  models <- list(
    single = y ~ single_step(1 | tag),
    both = y ~ single_step(1 | tag, group = groups, Gamma = Gamma),
    meta = y ~ metafounder(1 | tag, group = groups, Gamma = Gamma)
  )
  for (model in names(models)) {
    p <- hs_build_bridge_payload(w45_spec(models[[model]], bundle))
    expect_identical(p$ids, ids)
    expect_identical(p$metadata$observed_ids, ids[j])
    expect_equal(unname(as.matrix(p$Z)), diag(3)[j, ])
    if (model != "meta") {
      expect_identical(p$genotyped_rows, c(1L, 3L))
      expect_equal(p$markers, cbind(c(0, 2), c(1, 0)))
    }
    if (model != "single") {
      expected <- stats::setNames(c("400000", "500000", "400000"), ids)
      expect_identical(p$group_of, expected)
      expect_equal(p$Gamma, unname(Gamma))
    }
  }
})

test_that("second effects keep the IDs used by the pedigree and the bundle", {
  withr::local_options(list(scipen = 0))
  ped <- data.frame(
    id = c(100000L, 200000L, 300000L, 400000L),
    sire = NA,
    dam = c(NA, NA, 200000L, 100000L)
  )
  dat <- data.frame(
    tag = c(300000, 400000, 300000, 400000),
    mum = c(200000, 100000, 200000, 100000),
    y = c(2, 4, 3, 6)
  )
  bundle <- hs_data(dat, pedigree = ped, id = "tag")
  s <- w45_spec(y ~ animal(1 | tag) + permanent(1 | tag), bundle)
  expect_identical(s$random$permanent$values, s$random$animal$values)
  m <- w45_spec(y ~ animal(1 | tag) + maternal_genetic(1 | mum), bundle)
  p <- hs_build_bridge_payload(m)
  expect_equal(unname(as.matrix(p$Z2)), diag(4)[c(2, 1, 2, 1), ])
  e <- w45_spec(y ~ animal(1 | tag) + common_env(1 | mum), bundle)
  i <- w45_spec(y ~ animal(1 | tag) + (1 | mum), bundle)
  expect_identical(e$random$common_env$levels, c("200000", "100000"))
  expect_identical(
    i$random$iid_effects[[1L]]$values, m$random$maternal_genetic$values
  )
})

test_that("multivariate preview counts records including partially observed animals", {
  bundle <- w45_bundle()
  s <- model_spec(cbind(z, y) ~ animal(1 | tag) + permanent(1 | tag), bundle)
  expect_identical(s$dimensions$observations, 5L)
  expect_identical(summary(s)$model$observations, 5L)
  expect_output(print(s), "observations: 5")
  expect_identical(s$animal$observed_id_index, c(3L, 1L, 2L, 3L, 2L))
  expect_identical(s$payload$metadata$trait_names, c("z", "y"))
  expected <- as.matrix(bundle$phenotypes[c("z", "y")])
  expect_equal(unname(s$payload$Y), unname(expected))
})

test_that("numeric IDs give the same REML fit and named EBVs as direct Julia [live]", {
  hs_require_bridge("supplied relationship ID parity")
  withr::local_options(list(scipen = 0))
  # Construct incidence from integer positions, independently of the R parser.
  # Column 4 has no records. Its prediction comes only from its relatives.
  labels <- c(7, 5, 3, 8, 2, 4, 6, 1)
  ids <- paste0(labels, "00000")
  K <- 0.6 ^ abs(outer(labels, labels, "-"))
  dimnames(K) <- list(ids, ids)
  Q <- solve(K)
  j <- rep(c(5, 1, 8, 2, 7, 3, 6), 4)
  Z <- diag(length(ids))[j, ]
  X <- cbind(1, rep(c(-1, 0, 0, 1), each = 7))
  set.seed(4506)
  dat <- data.frame(
    id = labels[j] * 1e5,
    x = X[, 2],
    y = 2 + X[, 2] / 2 + c(1, -2, 1, 0, -1, 2, 0, 1)[j] +
      stats::rnorm(length(j), sd = 0.5)
  )
  hs_julia_setup(hs_default_julia_project())
  JuliaCall::julia_assign("w45_y", dat$y)
  JuliaCall::julia_assign("w45_X", X)
  JuliaCall::julia_assign("w45_Z", Z)
  JuliaCall::julia_assign("w45_Q", Q)
  JuliaCall::julia_assign("w45_ids", ids)
  JuliaCall::julia_command(paste(
    "w45_spec = HSquared.animal_model_spec(",
    "w45_y, w45_X, w45_Z, w45_Q; ids = string.(w45_ids), method = :REML);",
    "w45_fit = HSquared.fit_ai_reml(w45_spec;",
    "initial = (sigma_a2 = 1.0, sigma_e2 = 1.0), iterations = 2000);"
  ))
  expect_true(JuliaCall::julia_eval("w45_fit.converged"))
  vc <- JuliaCall::julia_eval(paste(
    "[w45_fit.variance_components.sigma_a2,",
    "w45_fit.variance_components.sigma_e2]"
  ))
  expect_true(all(is.finite(vc) & vc > 0.05))
  ll <- JuliaCall::julia_eval(paste(
    "HSquared.sparse_reml_loglik(w45_spec,",
    "w45_fit.variance_components.sigma_a2,",
    "w45_fit.variance_components.sigma_e2).loglik"
  ))
  # Independent conditional means from the marginal covariance at Julia's fit.
  V <- vc[1] * K[j, j] + diag(vc[2], length(j))
  ViX <- solve(V, X)
  beta <- solve(crossprod(X, ViX), crossprod(ViX, dat$y))
  ebv <- drop(vc[1] * K[, j] %*% solve(V, dat$y - X %*% beta))
  expect_gt(abs(ebv[4]), 0.01)
  formulas <- list(
    genomic = y ~ x + genomic(1 | id, Ginv = Q),
    single_step = y ~ x + single_step(1 | id, Hinv = Q),
    relmat = y ~ x + relmat(1 | id, K = K),
    precision = y ~ x + precision(1 | id, Q = Q)
  )
  for (target in names(formulas)) {
    fit <- hsquared(
      formulas[[target]],
      data = dat,
      control = hs_control(
        engine = "julia",
        engine_control = list(target = target, iterations = 2000L)
      )
    )
    expect_true(fit$result$converged)
    components <- variance_components(fit)
    expect_identical(components$component, c(target, "residual"))
    expect_equal(components$estimate, vc, tolerance = 1e-6)
    expect_equal(as.numeric(stats::logLik(fit)), ll, tolerance = 1e-8)
    bv <- breeding_values(fit)
    expect_identical(bv$id, ids)
    expect_equal(bv$value, unname(ebv), tolerance = 1e-6)
    expect_equal(
      as.numeric(stats::fitted(fit)),
      drop(X %*% beta + Z %*% ebv),
      tolerance = 1e-6
    )
  }
})
