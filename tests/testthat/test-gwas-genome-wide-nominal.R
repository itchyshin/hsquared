# The nominal columns of gwas(genome_wide = TRUE) are those of plain
# method = "single": each marker regression uses its own residual variance. The
# permutation test itself still runs on the scale of the fit's residual variance,
# so its threshold is moved to the scale of the `lod` column.

nominal_columns <- c(
  "marker",
  "effect",
  "se",
  "z",
  "chisq",
  "p_value",
  "bonferroni_p",
  "bh_qvalue",
  "lod"
)

# unrelated animals with one record each
nominal_fit <- function(y, sigma_e2 = 0.5) {
  n <- length(y)
  hsquared:::hs_new_fit(
    spec = list(
      method = "REML",
      family = list(family = "gaussian", link = "identity"),
      target = "ai_reml"
    ),
    payload = list(
      y = as.numeric(y),
      X = matrix(1, n, 1),
      Z = methods::as(diag(n), "CsparseMatrix"),
      pedigree = list(
        id = paste0("a", seq_len(n)),
        sire = rep(NA_character_, n),
        dam = rep(NA_character_, n)
      )
    ),
    result = list(
      variance_components = data.frame(
        component = c("animal", "residual"),
        estimate = c(0.5, sigma_e2),
        stringsAsFactors = FALSE
      )
    )
  )
}

nominal_markers <- function(M) {
  dimnames(M) <- list(paste0("a", seq_len(nrow(M))), paste0("m", seq_len(ncol(M))))
  M
}

nominal_scan <- function(fit, M, ...) {
  gwas(fit, M, method = "single", n_permutations = 19L, ...)
}

# the engine's own answer to the last genome-wide call, from its Julia inputs
nominal_engine <- function() {
  JuliaCall::julia_command(paste(
    "hsq_direct = HSquared.genome_wide_marker_scan(hsq_y, hsq_X, hsq_markers;",
    "n_permutations = hsq_nperm, alpha = hsq_alpha, sigma_e2 = hsq_sigma_e2,",
    "marker_ids = hsq_marker_ids, rng = Random.MersenneTwister(hsq_seed));"
  ))
  list(
    chisq = JuliaCall::julia_eval("collect(Float64, hsq_direct.chisq)"),
    threshold = JuliaCall::julia_eval("hsq_direct.genome_wide_threshold"),
    p = JuliaCall::julia_eval(
      "collect(Float64, hsq_direct.genome_wide_p_values)"
    )
  )
}

skip_nominal_live <- function() {
  hs_skip_live_julia()
  testthat::skip_if_not(
    hsquared:::hs_julia_bridge_available(),
    "JuliaCall, Julia, and local HSquared.jl are required for the live gwas scan."
  )
}

test_that("genome_wide gives the plain single scan's nominal columns [live]", {
  skip_nominal_live()
  y <- (7 * (1:12)) %% 11
  M <- nominal_markers(outer(1:12, 1:3, function(i, j) {
    (i^2 * (j + 3) + 5 * i * j) %% 11 %% 3
  }))
  half <- nominal_scan(nominal_fit(y, 0.5), M, genome_wide = TRUE)
  engine <- nominal_engine()
  most <- nominal_scan(nominal_fit(y, 0.9), M, genome_wide = TRUE)
  plain <- nominal_scan(nominal_fit(y, 0.5), M)
  for (column in nominal_columns) {
    expect_identical(half[[column]], plain[[column]])
    expect_identical(most[[column]], plain[[column]])
  }
  expect_identical(half$genome_wide_p, engine$p)
  expect_identical(half$genome_wide_p, most$genome_wide_p)
  expect_equal(
    attr(half, "calibration")$threshold,
    attr(most, "calibration")$threshold,
    tolerance = 1e-10
  )
})

test_that("genome_wide keeps the markers at or above the threshold [live]", {
  skip_nominal_live()
  set.seed(20261223)
  above <- integer()
  for (n in c(3L, 4L, 6L, 12L, 40L)) {
    for (rep in 1:8) {
      # few distinct values make permutations tie with the observed scan
      y <- if (rep %% 2L) stats::rnorm(n) else sample(0:2, n, replace = TRUE)
      M <- nominal_markers(matrix(sample(0:2, 4L * n, replace = TRUE), n))
      varies <- function(x) length(unique(x)) > 1L
      if (!varies(y) || !all(apply(M, 2L, varies))) {
        next
      }
      fit <- nominal_fit(y, sigma_e2 = stats::runif(1L, 0.1, 2))
      # a marker that fits the phenotype exactly may leave no residual variance;
      # then plain single stops too
      scan <- tryCatch(
        nominal_scan(fit, M, genome_wide = TRUE, seed = rep),
        error = conditionMessage
      )
      if (is.character(scan)) {
        expect_match(scan, "residual mean square must be positive")
        expect_error(nominal_scan(fit, M), "residual mean square must be")
        next
      }
      engine <- nominal_engine()
      threshold <- attr(scan, "calibration")$threshold
      expect_identical(scan$genome_wide_p, engine$p)
      was <- engine$chisq >= engine$threshold
      # markers with the same association can round to both sides of the engine's
      # threshold; all of them then reach the reported one
      tied <- abs(engine$chisq - engine$threshold) <= 1e-12 * engine$threshold
      split <- any(was & tied) && any(!was & tied)
      expect_identical(
        scan$lod >= threshold,
        if (split) was | tied else was
      )
      above <- c(above, sum(scan$lod >= threshold))
    }
  }
  expect_true(length(above) > 15L && any(above == 0L) && any(above > 0L))
})

test_that("genome_wide edge cases of the nominal columns [live]", {
  skip_nominal_live()
  # half of the permutations fit a marker exactly, so no marker short of an
  # exact fit reaches the threshold
  M <- nominal_markers(1 * outer(1:6, 1:3, function(i, j) i == j + 1L))
  one <- nominal_fit(c(1, 0, 0, 0, 0, 0))
  scan <- nominal_scan(one, M, genome_wide = TRUE)
  engine <- nominal_engine()
  expect_true(is.finite(attr(scan, "calibration")$threshold))
  expect_false(any(scan$lod >= attr(scan, "calibration")$threshold))
  expect_false(any(engine$chisq >= engine$threshold))
  expect_identical(scan$se, nominal_scan(one, M)$se)
  # the refusals keep their text
  expect_error(
    nominal_scan(nominal_fit(rep(4, 6)), M, genome_wide = TRUE),
    "GWAS calibration `threshold` must be positive and finite.",
    fixed = TRUE
  )
  constant <- M
  constant[, 2L] <- 1
  expect_error(
    nominal_scan(one, constant, genome_wide = TRUE),
    "marker m2 is collinear with X",
    fixed = TRUE
  )
  # two records leave nothing to estimate a residual variance from
  expect_error(
    nominal_scan(
      nominal_fit(1:2),
      nominal_markers(diag(2)),
      genome_wide = TRUE
    ),
    "The single-marker OLS regression has no residual degrees of freedom.",
    fixed = TRUE
  )
})

test_that("the threshold follows the lod column to its new scale", {
  lod_threshold <- function(...) hsquared:::hs_gwas_lod_threshold(...)
  y <- c(1, 4, 2, 8, 5, 7)
  sst <- sum((y - mean(y))^2)
  new_lod <- function(chisq, s2) {
    chisq * s2 * (length(y) - 2) / (sst - chisq * s2) / (2 * log(10))
  }
  chisq <- c(1, 9, 20)
  expect_equal(
    lod_threshold(10, chisq, new_lod(chisq, 0.5), y, 0.5),
    new_lod(10, 0.5),
    tolerance = 1e-14
  )
  # a tie stays a tie, whichever way the two calculations round
  for (shift in c(1 - 1e-15, 1, 1 + 1e-15)) {
    lod <- new_lod(chisq, 0.5) * shift
    expect_identical(
      lod >= lod_threshold(9, chisq, lod, y, 0.5),
      c(FALSE, TRUE, TRUE)
    )
    just_above <- 9 * (1 + 2 * .Machine$double.eps)
    expect_identical(
      lod >= lod_threshold(just_above, chisq, lod, y, 0.5),
      c(FALSE, FALSE, TRUE)
    )
  }
  # equally associated markers that rounding splits all reach it, also next to an
  # exact fit, where their LOD scores are rounding noise. No marker reaches it
  # when only rounding puts them just below.
  below <- 9 * (1 - .Machine$double.eps)
  noisy <- c(1e60, 3e60, 0.2, 5e60)
  expect_identical(
    noisy >= lod_threshold(9, c(below, 9, 7, below), noisy, y, 0.5),
    c(TRUE, TRUE, FALSE, TRUE)
  )
  near <- new_lod(c(below, 7), 0.5)
  expect_false(any(near >= lod_threshold(9, c(below, 7), near, y, 0.5)))
  # a threshold that only an exact fit reaches is finite and above every marker
  exact <- lod_threshold(sst / 0.5, chisq, new_lod(chisq, 0.5), y, 0.5)
  expect_true(is.finite(exact) && all(new_lod(chisq, 0.5) < exact))
})
