# hsquared#399 prototype: `options(hsquared.genomic_solver = "spectral")` asks the
# genomic boundary wrapper to accept its profile optimum without dense AI-REML.
# It must agree with the default route and leave every boundary decision alone.

hs_399_fit <- function(solver, dat, markers, se_method = "ai") {
  withr::local_options(hsquared.genomic_solver = solver)
  suppressWarnings(hsquared(
    y ~ sex + genomic(1 | id, markers = markers),
    data = dat,
    family = stats::gaussian(),
    control = hs_control(
      engine = "julia",
      se_method = se_method,
      engine_control = list(target = "genomic")
    )
  ))
}

hs_399_data <- function(seed, heritable) {
  set.seed(399)
  n <- 80L
  markers <- matrix(stats::rbinom(n * 300L, 2, 0.3), n, 300L)
  ids <- sprintf("g%03d", seq_len(n))
  rownames(markers) <- ids
  genetic <- as.numeric(scale(markers %*% stats::rnorm(300L)))
  sex <- rep(c("f", "m"), length.out = n)
  set.seed(seed)
  noise <- stats::rnorm(n)
  list(
    dat = data.frame(
      y = if (heritable) genetic + noise else noise,
      sex = sex,
      id = ids
    ),
    markers = markers
  )
}

test_that("spectral genomic solver matches the default route on interior fits [live]", {
  hs_skip_live_julia()
  testthat::skip_if_not(
    hsquared:::hs_julia_bridge_available(),
    "JuliaCall, Julia, and local HSquared.jl are required for live GREML."
  )
  taken <- 0L
  for (se_method in c("ai", "observed")) {
    sim <- hs_399_data(seed = 1L, heritable = TRUE)
    current <- hs_399_fit("ai_reml", sim$dat, sim$markers, se_method)
    spectral <- hs_399_fit("spectral", sim$dat, sim$markers, se_method)
    expect_identical(current$result$genomic_boundary$status, "interior")
    expect_identical(spectral$result$genomic_boundary$status, "interior")
    expect_identical(current$result$genomic_boundary$reason, "ai_interior")
    expect_identical(
      spectral$result$genomic_boundary$reason,
      "spectral_profile_interior"
    )
    taken <- taken + 1L
    expect_null(current$result$diagnostics$genomic_solver)
    expect_identical(spectral$result$diagnostics$genomic_solver, "spectral")
    expect_identical(
      spectral$result$diagnostics$variance_components,
      "estimated_genomic_spectral_reml"
    )
    expect_true(spectral$result$converged)
    expect_identical(spectral$result$se_method, se_method)
    expect_equal(
      variance_components(spectral)$estimate,
      variance_components(current)$estimate,
      tolerance = 1e-5
    )
    expect_equal(
      heritability(spectral)$estimate,
      heritability(current)$estimate,
      tolerance = 1e-6
    )
    expect_equal(
      as.numeric(stats::logLik(spectral)),
      as.numeric(stats::logLik(current)),
      tolerance = 1e-8
    )
    expect_equal(
      heritability_standard_error(spectral)$se,
      heritability_standard_error(current)$se,
      tolerance = 1e-4
    )
    expect_equal(
      spectral$result$variance_component_se$se,
      current$result$variance_component_se$se,
      tolerance = 1e-4
    )
    expect_equal(
      breeding_values(spectral)$value,
      breeding_values(current)$value,
      tolerance = 1e-5
    )
    expect_identical(breeding_values(spectral)$id, breeding_values(current)$id)
    expect_equal(fixef(spectral), fixef(current), tolerance = 1e-6)
    expect_identical(names(spectral$result), names(current$result))
  }
  expect_identical(taken, 2L)
})

test_that("spectral genomic solver leaves boundary decisions to the default route [live]", {
  hs_skip_live_julia()
  testthat::skip_if_not(
    hsquared:::hs_julia_bridge_available(),
    "JuliaCall, Julia, and local HSquared.jl are required for live GREML."
  )
  statuses <- character()
  for (seed in 1:8) {
    sim <- hs_399_data(seed = seed, heritable = FALSE)
    current <- hs_399_fit("ai_reml", sim$dat, sim$markers)
    spectral <- hs_399_fit("spectral", sim$dat, sim$markers)
    status <- current$result$genomic_boundary$status
    statuses <- c(statuses, status)
    if (status %in% c("boundary_lower", "boundary_upper", "boundary_unresolved")) {
      # The whole result is the default route's, not only the status.
      expect_identical(spectral$result$genomic_boundary, current$result$genomic_boundary)
      expect_identical(
        variance_components(spectral)$estimate,
        variance_components(current)$estimate
      )
      expect_null(spectral$result$diagnostics$genomic_solver)
      expect_identical(
        spectral$result$diagnostics$variance_components,
        "estimated_genomic_ai_reml"
      )
    } else {
      expect_identical(spectral$result$genomic_boundary$status, "interior")
    }
  }
  # The seeds must reach a boundary, or this test checks nothing.
  expect_true(any(statuses == "boundary_lower"))
})

test_that("an unknown hsquared.genomic_solver option is refused [live]", {
  hs_skip_live_julia()
  testthat::skip_if_not(
    hsquared:::hs_julia_bridge_available(),
    "JuliaCall, Julia, and local HSquared.jl are required for live GREML."
  )
  sim <- hs_399_data(seed = 1L, heritable = TRUE)
  expect_error(
    hs_399_fit("dense", sim$dat, sim$markers),
    "hsquared.genomic_solver"
  )
})
