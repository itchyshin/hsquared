test_that("repeated engine controls cannot silently select a model or a limit", {
  for (keys in list(
    list(target = "ai_reml", target = "sparse_reml"),
    list(iterations = 1L, iterations = 500L),
    list(max_dense_cells = 1e6, max_dense_cells = -1),
    list(skip_pev_reliability = TRUE, skip_pev_reliability = FALSE),
    list(julia_project = "one", julia_project = "two")
  )) {
    pattern <- paste0("engine_control.*", names(keys)[1], ".*once")
    expect_error(hs_control(engine_control = keys), pattern)
  }
  for (bad in c("", "  ", NA_character_)) {
    keys <- stats::setNames(list("ai_reml", 100L), c("target", bad))
    expect_error(hs_control(engine_control = keys), "named list")
  }
})

test_that("variance and start fields cannot shadow one another", {
  for (target in c("henderson_mme", "metafounder", "snp_blup")) {
    component <- if (target == "snp_blup") "sigma_g2" else "sigma_a2"
    vc <- stats::setNames(c(20, 40, 2000), c(component, "sigma_e2", component))
    make_control <- function(x) {
      hs_control("julia", engine_control = list(target = target, variance_components = x))
    }
    for (bad in list(vc, as.list(rev(vc)))) {
      expect_error(make_control(bad), paste0("variance_components.*", component, ".*once"))
    }
    good <- vc[2:1]
    expect_identical(make_control(good)$engine_control$variance_components, good)
    good_list <- lapply(good, as.integer)
    expect_identical(make_control(good_list)$engine_control$variance_components, good_list)
    expect_error(make_control(c(good, typo = 1)), "variance_components.*typo")
    expect_error(make_control(c(good, 2)), "variance_components.*name")
    for (value in list("40", TRUE, factor("40"), c(1, 2), matrix(40))) {
      bad <- as.list(good)
      bad$sigma_e2 <- value
      expect_error(make_control(bad), "variance_components.*sigma_e2.*numeric")
    }
  }

  for (initial in list(
    c(sigma_a2 = 2, sigma_e2 = 3, sigma_a2 = 4),
    list(G0 = diag(2), R0 = diag(2), G0 = diag(2) * 2),
    list(G_dm = diag(2), sigma_e2 = 1, sigma_e2 = 2)
  )) {
    expect_error(hs_control(engine_control = list(initial = initial)), "initial.*once")
  }
})

test_that("univariate starts cannot discard extra fields or coerce non-numeric values", {
  for (target in c("ai_reml", "sparse_reml", "genomic", "single_step", "precision")) {
    control <- function(x) {
      hs_control("julia", engine_control = list(target = target, initial = x))
    }
    expect_error(control(c(sigma_a2 = 1, sigma_e2 = 2, typo = 4)), "initial.*typo")
    expect_error(control(list(sigma_a2 = TRUE, sigma_e2 = 2)), "initial.*sigma_a2.*numeric")
  }
})

test_that("unambiguous positional and matrix starts pass through unchanged", {
  for (keys in list(
    list(initial = list(G0 = diag(2), P0 = diag(2), R0 = diag(2))),
    list(target = "multi_effect", initial = c(2, 3, 4, 5)),
    list(target = "multi_effect", initial = c(2, nest = 3, nest = 4, 5)),
    list(target = "multivariate", initial = list(G0 = diag(2), R0 = diag(2))),
    list(target = "direct_maternal", initial = list(G_dm = diag(2), sigma_e2 = 1)),
    list(target = "ai_reml", initial = c(sigma_e2 = 3, sigma_a2 = 2)),
    list(target = "snp_blup", variance_components = NULL)
  )) {
    expect_identical(hs_control("julia", engine_control = keys)$engine_control, keys)
  }
})

test_that("dispatch retains its target-specific unsupported control diagnostic", {
  keys <- list(target = "ai_reml", variance_components = c(1, 1))
  expect_identical(hs_control("julia", engine_control = keys)$engine_control, keys)
})
