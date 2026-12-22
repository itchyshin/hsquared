# Parity cell 28: the Julia three-field payload, read through the R package's own
# command and normalizer (HSquared.jl test/a3_three_field.jl uses the same
# fixture: V_A = 0.4, intercept 0.3, V_RE = V_O = 0).
#   h2_latent      = V_A / (V_A + V_RE + V_O)                (Eq 4)
#   h2_liability   = V_A / (V_A + V_RE + V_O + pi^2/3)       (Eq 24, logit)
#   h2_observation = V_A / (expm1(V) + exp(-(mu + V/2)))     (Eq 26, Poisson)
# hs_normalize_nongaussian_three_field_v09() recomputes these closed forms and
# stops when Julia disagrees; only the fit is replaced by the fixed fixture.

test_that("cell 28: Julia three-field payload passes the R normalizer [live]", {
  project <- hsquared:::hs_default_julia_project()
  hs_require_bridge("cell 28 three-field parity", project = project)
  hsquared:::hs_julia_setup(project)

  julia_raw <- function(family, n_trials = NULL) {
    JuliaCall::julia_command(sprintf(
      paste(
        "hsq_y = [0.0, 1.0]; hsq_fit = HSquared.NonGaussianFit(",
        "(sigma_a2 = 0.4,), -12.5, [0.3], [0.0, 0.0], [\"a\", \"b\"], true,",
        ":%s, :laplace, %s, nothing, false, nothing);"
      ),
      family,
      if (is.null(n_trials)) "nothing" else n_trials
    ))
    cmd <- hsquared:::hs_nongaussian_three_field_julia_command(
      family,
      "laplace",
      n_trials = n_trials
    )
    # Keep everything after the fit: the payload call and the R-facing Dict.
    after_fit <- regexpr("hsq_result = ", cmd, fixed = TRUE)
    expect_gt(after_fit, 0L)
    JuliaCall::julia_command(substring(cmd, after_fit))
    JuliaCall::julia_eval("hsq_ng_raw")
  }
  normalize <- function(raw) {
    hsquared:::hs_normalize_nongaussian_three_field_v09(
      raw,
      list(y = c(0, 1))
    )
  }

  va <- 0.4
  mu <- 0.3
  raw <- julia_raw("poisson")
  res <- normalize(raw)
  expect_equal(res$h2_latent, 1, tolerance = 1e-12)
  expect_equal(
    res$h2_observation,
    va / (expm1(va) + exp(-(mu + va / 2))),
    tolerance = 1e-12
  )
  raw$h2_observation <- raw$h2_observation * (1 + 1e-6)
  expect_error(normalize(raw), "h2_observation")

  for (n_trials in list(NULL, 3L)) {
    family <- if (is.null(n_trials)) "bernoulli" else "binomial"
    raw <- julia_raw(family, n_trials)
    res <- normalize(raw)
    expect_equal(res$h2_latent, 1, tolerance = 1e-12)
    expect_equal(res$h2_liability, va / (va + pi^2 / 3), tolerance = 1e-12)
    raw$h2_liability <- raw$h2_liability * (1 + 1e-6)
    expect_error(normalize(raw), "h2_liability")
  }
})
