# Post-fit relatedness-corrected marker scan, gwas(fit, markers). The result
# assembly + guards are checked without an engine; a skip-guarded live test
# fits a tiny animal model, runs the scan, and verifies it matches the engine's
# mixed_model_marker_scan element-wise (and differs from a fixed-effect scan, so
# the relationship correction genuinely enters). The p-values are NOT
# genome-wide calibrated; Julia's fixed-panel smoke does not activate an R
# threshold.

hs_mock_gwas_fit <- function(
  n = 4,
  family = "gaussian",
  components = c("animal", "residual")
) {
  hsquared:::hs_new_fit(
    spec = list(
      method = "REML",
      family = list(family = family, link = "identity"),
      target = "ai_reml"
    ),
    payload = list(
      y = as.numeric(seq_len(n)),
      X = matrix(1, n, 1),
      Z = methods::as(diag(n), "CsparseMatrix"),
      pedigree = list(
        id = letters[seq_len(n)],
        sire = rep(NA_character_, n),
        dam = rep(NA_character_, n)
      )
    ),
    result = list(
      variance_components = data.frame(
        component = components,
        estimate = rep(1, length(components)),
        stringsAsFactors = FALSE
      )
    )
  )
}

test_that("the gwas normalizer assembles the marker-scan table with the caveat", {
  raw <- list(
    marker_ids = c("m1", "m2"),
    effects = c(0.3, -0.1),
    standard_errors = c(0.1, 0.2),
    z_scores = c(3, -0.5),
    chisq = c(9, 0.25),
    p_values = c(0.0027, 0.617),
    bonferroni = c(0.0054, 1),
    bh = c(0.0054, 0.617),
    lod = c(9, 0.25) / (2 * log(10))
  )
  g <- hsquared:::hs_normalize_gwas_result(raw)

  expect_s3_class(g, "hs_gwas")
  expect_equal(
    names(g),
    c(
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
  )
  expect_equal(g$marker, c("m1", "m2"))
  expect_equal(g$lod, g$chisq / (2 * log(10)))
  expect_output(print(g), "NOT genome-wide calibrated")
  expect_equal(attr(g, "scan_method"), "mixed")
  expect_equal(gwas_table(g), as.data.frame(g))
  scan_lod <- lod_scores(g)
  expect_equal(names(scan_lod), c("marker", "lod"))
  expect_equal(scan_lod$marker, g$marker)
  expect_equal(scan_lod$lod, g$lod)
  expect_equal(attr(gwas_table(g), "scan_method"), "mixed")
  expect_equal(attr(lod_scores(g), "scan_method"), "mixed")

  # the single-marker variant carries its method + a relatedness-uncorrected print
  g1 <- hsquared:::hs_normalize_gwas_result(raw, method = "single")
  expect_equal(attr(g1, "scan_method"), "single")
  expect_output(print(g1), "relatedness-UNcorrected")

  # the LOCO variant carries its method + a scale-mismatch / LOCO print
  gl <- hsquared:::hs_normalize_gwas_result(raw, method = "loco")
  expect_equal(attr(gl, "scan_method"), "loco")
  expect_output(print(gl), "leave-one-group-out")
  expect_output(print(gl), "scale mismatch")
})

test_that("the gwas normalizer consumes the serialized Julia marker-scan payload", {
  expected <- utils::read.csv(
    testthat::test_path(
      "fixtures",
      "marker_scan_parity",
      "expected_marker_scan_payload.csv"
    ),
    stringsAsFactors = FALSE
  )
  metadata <- utils::read.csv(
    testthat::test_path(
      "fixtures",
      "marker_scan_parity",
      "expected_metadata.csv"
    ),
    stringsAsFactors = FALSE
  )
  meta <- stats::setNames(metadata$value, metadata$field)
  raw <- list(
    marker_ids = expected$marker_id,
    effects = expected$effect,
    standard_errors = expected$standard_error,
    z_scores = expected$z_score,
    chisq = expected$chisq,
    p_values = expected$p_value,
    bonferroni = expected$bonferroni_p_value,
    bh = expected$bh_q_value,
    lod = expected$lod_score
  )

  g <- hsquared:::hs_normalize_gwas_result(raw)

  expect_s3_class(g, "hs_gwas")
  expect_equal(g$marker, expected$marker_id)
  expect_equal(g$effect, expected$effect, tolerance = 1e-12)
  expect_equal(g$se, expected$standard_error, tolerance = 1e-12)
  expect_equal(g$z, expected$z_score, tolerance = 1e-12)
  expect_equal(g$chisq, expected$chisq, tolerance = 1e-12)
  expect_equal(g$p_value, expected$p_value, tolerance = 1e-12)
  expect_equal(g$bonferroni_p, expected$bonferroni_p_value, tolerance = 1e-12)
  expect_equal(g$bh_qvalue, expected$bh_q_value, tolerance = 1e-12)
  expect_equal(g$lod, expected$lod_score, tolerance = 1e-12)
  expect_equal(g$lod, g$chisq / (2 * log(10)), tolerance = 1e-12)
  expect_equal(attr(g, "scan_method"), "mixed")
  expect_null(attr(g, "calibration"))
  expect_false("denominator" %in% names(g))
  expect_false("allele_frequency" %in% names(g))
  expect_output(print(g), "NOT genome-wide calibrated")

  expect_equal(meta[["engine"]], "HSquared.jl")
  expect_equal(meta[["target"]], "mixed_model_marker_scan")
  expect_equal(as.integer(meta[["n_markers"]]), nrow(expected))
  expect_equal(as.numeric(meta[["sigma_a2"]]), 1.2)
  expect_equal(as.numeric(meta[["sigma_e2"]]), 0.8)
  expect_equal(as.numeric(meta[["vanraden_scale"]]), 1.4861111111111112)
})

test_that("GWAS calibration metadata is absent unless a complete payload exists", {
  raw <- list(
    marker_ids = c("m1", "m2"),
    effects = c(0.3, -0.1),
    standard_errors = c(0.1, 0.2),
    z_scores = c(3, -0.5),
    chisq = c(9, 0.25),
    p_values = c(0.0027, 0.617),
    bonferroni = c(0.0054, 1),
    bh = c(0.0054, 0.617),
    lod = c(9, 0.25) / (2 * log(10))
  )

  g <- hsquared:::hs_normalize_gwas_result(raw)
  expect_null(attr(g, "calibration"))
})

test_that("GWAS calibration metadata validator rejects incomplete or inconsistent payloads", {
  calibration <- list(
    calibration_method = "permutation",
    threshold_scale = "p_value",
    threshold = 0.01,
    alpha = 0.05,
    empirical_type1 = 0.048,
    marker_panel_mode = "realistic_ld",
    scan_method = "mixed",
    n_replicates = 1000,
    seed = c(1L, 2L, 3L),
    engine = "HSquared.mixed_model_marker_scan",
    package_version = "0.1.0"
  )

  validated <- hsquared:::hs_validate_gwas_calibration_metadata(calibration)
  expect_equal(validated$calibration_method, "permutation")
  expect_equal(validated$threshold, 0.01)
  expect_equal(validated$n_replicates, 1000L)

  missing_field <- calibration
  missing_field$threshold <- NULL
  expect_error(
    hsquared:::hs_validate_gwas_calibration_metadata(missing_field),
    "missing field.*threshold"
  )

  none_method <- calibration
  none_method$calibration_method <- "none"
  expect_error(
    hsquared:::hs_validate_gwas_calibration_metadata(none_method),
    "other than `none`"
  )

  bad_p <- calibration
  bad_p$threshold <- 2
  expect_error(
    hsquared:::hs_validate_gwas_calibration_metadata(bad_p),
    "between 0 and 1"
  )

  bad_method <- calibration
  bad_method$scan_method <- "loco"
  expect_error(
    hsquared:::hs_validate_gwas_calibration_metadata(bad_method),
    "must match"
  )

  bad_reps <- calibration
  bad_reps$n_replicates <- 10.5
  expect_error(
    hsquared:::hs_validate_gwas_calibration_metadata(bad_reps),
    "positive whole number"
  )
})

test_that("the gwas normalizer preserves validated future calibration metadata", {
  raw <- list(
    marker_ids = "m1",
    effects = 0.3,
    standard_errors = 0.1,
    z_scores = 3,
    chisq = 9,
    p_values = 0.0027,
    bonferroni = 0.0027,
    bh = 0.0027,
    lod = 9 / (2 * log(10)),
    calibration = list(
      calibration_method = "fixed_panel_simulation",
      threshold_scale = "lod",
      threshold = 3.2,
      alpha = 0.05,
      empirical_type1 = 0.048,
      marker_panel_mode = "fixed",
      scan_method = "mixed",
      n_replicates = 200,
      seed = 20260621L,
      engine = "HSquared.mixed_model_marker_scan",
      package_version = "0.1.0"
    )
  )

  g <- hsquared:::hs_normalize_gwas_result(raw)
  calibration <- attr(g, "calibration")
  expect_type(calibration, "list")
  expect_equal(calibration$threshold_scale, "lod")
  expect_equal(calibration$marker_panel_mode, "fixed")
  expect_equal(calibration$scan_method, attr(g, "scan_method"))
  expect_equal(attr(gwas_table(g), "calibration"), calibration)
  expect_equal(attr(lod_scores(g), "calibration"), calibration)
})

test_that("hs_gwas_marker_groups guards the LOCO group map (no engine needed)", {
  M <- matrix(0, 4, 4)

  # non-LOCO methods reject a supplied group map outright (both mixed and single)
  expect_null(hsquared:::hs_gwas_marker_groups(NULL, M, "mixed"))
  expect_null(hsquared:::hs_gwas_marker_groups(NULL, M, "single"))
  expect_error(
    hsquared:::hs_gwas_marker_groups(c("a", "a", "b", "b"), M, "mixed"),
    "only used when"
  )
  expect_error(
    hsquared:::hs_gwas_marker_groups(c("a", "a", "b", "b"), M, "single"),
    "only used when"
  )

  # LOCO requires the map, the right length, no NA/empty, >= 2 distinct groups
  expect_error(hsquared:::hs_gwas_marker_groups(NULL, M, "loco"), "requires")
  expect_error(
    hsquared:::hs_gwas_marker_groups(c("a", "b"), M, "loco"),
    "one entry per marker"
  )
  expect_error(
    hsquared:::hs_gwas_marker_groups(c("a", "a", NA, "b"), M, "loco"),
    "missing"
  )
  expect_error(
    hsquared:::hs_gwas_marker_groups(c("a", "a", "", "b"), M, "loco"),
    "empty"
  )
  expect_error(
    hsquared:::hs_gwas_marker_groups(rep("chr1", 4), M, "loco"),
    "at least two distinct"
  )
  # the success path coerces non-character labels (a chromosome integer/factor
  # column is what real callers pass) via as.character
  expect_identical(
    hsquared:::hs_gwas_marker_groups(c(1L, 1L, 2L, 2L), M, "loco"),
    c("1", "1", "2", "2")
  )
  expect_identical(
    hsquared:::hs_gwas_marker_groups(factor(c("a", "a", "b", "b")), M, "loco"),
    c("a", "a", "b", "b")
  )
})

test_that("gwas() routes method='loco' through the group guard before the bridge", {
  # engine-free: the guard fires before any Julia call, so a mock fit suffices
  fit <- hs_mock_gwas_fit(n = 4)
  markers <- matrix(0, 4, 2, dimnames = list(letters[1:4], NULL))
  expect_error(
    gwas(fit, markers, method = "loco"),
    "requires"
  )
  expect_error(
    gwas(fit, markers, marker_groups = c("a", "b")),
    "only used when"
  )
})

test_that("gwas() refuses a fit with a variance component it would ignore (no engine needed)", {
  message_for <- function(components) {
    fit <- hs_mock_gwas_fit(components = components)
    tryCatch(
      gwas(fit, matrix(0, 4, 2, dimnames = list(letters[1:4], NULL))),
      error = function(e) conditionMessage(e)
    )
  }
  # repeatability, two-effect and multi-effect fits all carry animal + residual + one more
  for (extra in c("permanent", "common_env", "g")) {
    expect_identical(
      message_for(c("animal", extra, "residual")),
      paste0(
        "`gwas()` uses only the `animal` and `residual` variances. This fit also has `",
        extra,
        "`, which the scan would ignore, so its standard errors and p-values could be too small. ",
        "Use a fit with only the animal effect instead, for example `y ~ animal(1 | id, pedigree = ped)`; ",
        "the variance you left out then goes into the animal variance, the residual, or both, ",
        "so do not read heritability from the animal-only fit."
      )
    )
  }
  expect_match(
    message_for(c("animal", "permanent", "common_env", "residual")),
    "also has `permanent`, `common_env`, which the scan would ignore",
    fixed = TRUE
  )
  # `loco` and `single` with `genome_wide = TRUE` also read the fit's variances, so they refuse too
  rep_fit <- hs_mock_gwas_fit(components = c("animal", "permanent", "residual"))
  m4 <- matrix(0, 4, 2, dimnames = list(letters[1:4], NULL))
  expect_error(
    gwas(rep_fit, m4, method = "loco", marker_groups = c("a", "b")),
    "uses only the `animal` and `residual` variances",
    fixed = TRUE
  )
  expect_error(
    gwas(rep_fit, m4, method = "single", genome_wide = TRUE),
    "uses only the `animal` and `residual` variances",
    fixed = TRUE
  )
  # plain `single` reads neither variance: it is not refused for the extra variance
  # (it gets past the fit check and stops at the next, unrelated, marker-shape guard)
  expect_identical(
    hsquared:::hs_validate_gwas_fit(rep_fit, uses_variances = FALSE),
    TRUE
  )
  expect_error(
    gwas(rep_fit, matrix(0, 3, 2), method = "single"),
    "one row per animal"
  )
  # direct-maternal and random-regression fits have no `animal` component and stay refused
  expect_match(
    message_for(c("direct", "maternal", "covariance", "residual")),
    "needs a fit reporting `animal` and `residual`",
    fixed = TRUE
  )
  expect_match(
    message_for(c("K_g_legendre0", "K_g_legendre1", "residual")),
    "needs a fit reporting `animal` and `residual`",
    fixed = TRUE
  )
  # ... by every method, plain `single` included
  for (parts in list(
    c("direct", "maternal", "covariance", "residual"),
    c("K_g_legendre0", "K_g_legendre1", "residual")
  )) {
    expect_error(
      gwas(hs_mock_gwas_fit(components = parts), m4, method = "single"),
      "needs a fit reporting `animal` and `residual`",
      fixed = TRUE
    )
  }
})

test_that("gwas(method = 'single') on a repeatability fit equals the animal-only scan (live)", {
  hs_skip_live_julia()
  testthat::skip_if_not(
    hsquared:::hs_julia_bridge_available(),
    "JuliaCall, Julia, and local HSquared.jl are required for the live gwas scan."
  )
  set.seed(5)
  n <- 8
  markers <- matrix(
    sample(0:2, n * 3L, replace = TRUE),
    n,
    3L,
    dimnames = list(letters[seq_len(n)], NULL)
  )
  animal_only <- hs_mock_gwas_fit(n = n)
  animal_only$payload$y <- stats::rnorm(n)
  repeatability <- hs_mock_gwas_fit(
    n = n,
    components = c("animal", "permanent", "residual")
  )
  repeatability$payload$y <- animal_only$payload$y
  expect_error(gwas(repeatability, markers), "uses only the `animal` and `residual`")
  expect_error(
    gwas(repeatability, markers, method = "loco", marker_groups = c("a", "a", "b")),
    "uses only the `animal` and `residual`"
  )
  g_rep <- gwas(repeatability, markers, method = "single")
  g_one <- gwas(animal_only, markers, method = "single")
  expect_s3_class(g_rep, "hs_gwas")
  expect_equal(as.data.frame(g_rep), as.data.frame(g_one), ignore_attr = TRUE)
})

test_that("gwas() guards the fit type and the markers shape (no engine needed)", {
  expect_error(gwas(list(), matrix(0, 4, 2)), "Gaussian animal model")

  ng <- hs_mock_gwas_fit(family = "binomial")
  expect_error(gwas(ng, matrix(0, 4, 2)), "Gaussian")

  no_vc <- hs_mock_gwas_fit(components = "residual")
  expect_error(gwas(no_vc, matrix(0, 4, 2)), "variance components")

  fit <- hs_mock_gwas_fit(n = 4)
  expect_error(gwas(fit, matrix(0, 3, 2)), "one row per animal")
  expect_error(
    gwas(
      fit,
      matrix(0, 4, 2, dimnames = list(letters[1:4], NULL)),
      marker_ids = "only_one"
    ),
    "one entry per marker"
  )
  expect_error(
    gwas(fit, matrix(NA_real_, 4, 2, dimnames = list(letters[1:4], NULL))),
    "finite"
  )
})

test_that("GWAS markers follow the fit's normalized pedigree order", {
  pedigree_ids <- c("s1", "d1", "k1", "d2", "k2")
  payload <- list(pedigree = list(id = pedigree_ids))
  markers <- matrix(
    c(0, 1, 2, 1, 0),
    ncol = 1,
    dimnames = list(c("k1", "k2", "s1", "d1", "d2"), "snp1")
  )

  aligned <- hsquared:::hs_validate_gwas_markers(markers, payload)

  expect_identical(rownames(aligned), pedigree_ids)
  expect_equal(as.vector(aligned), c(2, 1, 0, 0, 1))

  rownames(markers)[1] <- "unknown"
  expect_error(
    hsquared:::hs_validate_gwas_markers(markers, payload),
    "row names must match"
  )
})

test_that("GWAS unnamed markers are not paired by row position", {
  pedigree_ids <- c("s1", "d1", "k1", "d2", "k2")
  payload <- list(pedigree = list(id = pedigree_ids))
  # User-order dosages with no row names. The old validator accepted these by
  # current row position, so s1 would have been scored as if it were k1.
  markers <- matrix(c(0, 1, 2, 1, 0), ncol = 1)

  expect_error(
    hsquared:::hs_validate_gwas_markers(markers, payload),
    "must have row names matching the fit's pedigree IDs"
  )
})

test_that("gwas() rejects variance components from a non-converged fit", {
  fit <- hs_mock_gwas_fit(n = 4)
  fit$result$converged <- FALSE

  expect_error(
    gwas(fit, matrix(0, 4, 2)),
    "did not converge.*variance components"
  )
})

test_that("single-marker GWAS uses each OLS residual mean square", {
  y <- c(1, 2, 4, 8, 16, 32)
  X <- cbind(intercept = 1, covariate = c(0, 1, 0, 1, 0, 1))
  markers <- cbind(
    m1 = c(0, 0, 1, 1, 2, 2),
    m2 = c(0, 1, 2, 0, 1, 2)
  )

  actual <- hsquared:::hs_gwas_single_ols_residual_mse(y, X, markers)
  expected <- vapply(
    seq_len(ncol(markers)),
    function(j) {
      fit <- stats::lm.fit(cbind(X, markers[, j] - mean(markers[, j])), y)
      sum(fit$residuals^2) / (length(y) - fit$rank)
    },
    numeric(1L)
  )

  expect_equal(actual, expected)
  expect_false(isTRUE(all.equal(actual, rep(1, ncol(markers)))))
})

test_that("gwas() runs a live relatedness-corrected scan matching the engine", {
  hs_skip_live_julia()
  testthat::skip_if_not(
    hsquared:::hs_julia_bridge_available(),
    "JuliaCall, Julia, and local HSquared.jl are required for the live gwas scan."
  )

  set.seed(11)
  ped <- data.frame(
    id = c("s1", "s2", "d1", "d2", paste0("a", 1:16)),
    sire = c(NA, NA, NA, NA, rep(c("s1", "s2"), 8)),
    dam = c(NA, NA, NA, NA, rep(c("d1", "d2"), 8))
  )
  n <- nrow(ped)
  # Pedigree-structured breeding values so the additive variance is identifiable
  # and the AI-REML fit stays off the zero boundary.
  bv <- stats::setNames(numeric(n), ped$id)
  for (i in seq_len(n)) {
    s <- ped$sire[i]
    d <- ped$dam[i]
    bv[i] <- if (is.na(s)) {
      stats::rnorm(1)
    } else {
      0.5 * (bv[[s]] + bv[[d]]) + stats::rnorm(1, sd = sqrt(0.5))
    }
  }
  x <- stats::rnorm(n)
  dat <- data.frame(
    y = 1 + 0.5 * x + bv + stats::rnorm(n),
    id = ped$id,
    x = x
  )
  fit <- hsquared(
    y ~ x + animal(1 | id, pedigree = ped),
    data = dat,
    family = stats::gaussian(),
    REML = TRUE
  )

  M <- matrix(sample(0:2, n * 4L, replace = TRUE), n, 4L)
  rownames(M) <- ped$id
  g <- gwas(fit, M, marker_ids = paste0("m", 1:4))

  expect_s3_class(g, "hs_gwas")
  expect_equal(nrow(g), 4L)
  expect_equal(g$marker, paste0("m", 1:4))
  expect_true(all(g$p_value >= 0 & g$p_value <= 1))
  expect_true(all(is.finite(g$effect)))
  expect_equal(g$lod, g$chisq / (2 * log(10)), tolerance = 1e-10)

  # The gwas() bridge left hsq_y/X/Z/Ainv/markers/sigma assigned; recompute the
  # engine scan directly and assert element-wise parity.
  direct_p <- JuliaCall::julia_eval(
    "HSquared.mixed_model_marker_scan(hsq_y, hsq_X, hsq_Z, hsq_Ainv, hsq_markers, hsq_sigma_a2, hsq_sigma_e2).p_values"
  )
  expect_equal(g$p_value, direct_p, tolerance = 1e-10)
  direct_eff <- JuliaCall::julia_eval(
    "HSquared.mixed_model_marker_scan(hsq_y, hsq_X, hsq_Z, hsq_Ainv, hsq_markers, hsq_sigma_a2, hsq_sigma_e2).effects"
  )
  expect_equal(g$effect, direct_eff, tolerance = 1e-10)

  # The relatedness-corrected scan differs from a fixed-effect scan: Z/Ainv
  # genuinely enter (not a fixed-effect screen mislabelled).
  fixed_p <- JuliaCall::julia_eval(
    "HSquared.single_marker_scan(hsq_y, hsq_X, hsq_markers; sigma_e2 = hsq_sigma_e2).p_values"
  )
  expect_false(isTRUE(all.equal(g$p_value, fixed_p)))

  # method = "single" uses the relatedness-UNcorrected OLS scan with each
  # marker regression's own residual mean square.
  g_single <- gwas(fit, M, marker_ids = paste0("m", 1:4), method = "single")
  expect_s3_class(g_single, "hs_gwas")
  expect_equal(attr(g_single, "scan_method"), "single")
  direct_single_p <- JuliaCall::julia_eval(
    "[only(s.p_values) for s in hsq_single_scans]"
  )
  expect_equal(g_single$p_value, direct_single_p, tolerance = 1e-10)
  # ... and it differs from the relatedness-corrected mixed scan.
  expect_false(isTRUE(all.equal(g_single$p_value, g$p_value)))

  # method = "loco": per-group genomic relationship correction. Two chromosomes.
  grp <- c("chr1", "chr1", "chr2", "chr2")
  g_loco <- gwas(
    fit,
    M,
    marker_ids = paste0("m", 1:4),
    method = "loco",
    marker_groups = grp
  )
  expect_s3_class(g_loco, "hs_gwas")
  expect_equal(attr(g_loco, "scan_method"), "loco")
  expect_equal(nrow(g_loco), 4L)
  expect_true(all(g_loco$p_value >= 0 & g_loco$p_value <= 1))

  # The loco branch left hsq_prec / hsq_groups / hsq_markers(record-level)
  # assigned; recompute the engine LOCO scan directly and assert parity.
  loco_p <- JuliaCall::julia_eval(
    "HSquared.loco_mixed_model_marker_scan(hsq_y, hsq_X, hsq_Z, hsq_prec, hsq_groups, hsq_markers, hsq_sigma_a2, hsq_sigma_e2).p_values"
  )
  expect_equal(g_loco$p_value, loco_p, tolerance = 1e-10)

  # A chr1 marker matches a single mixed scan that uses the chr1 precision
  # (the leave-out genuinely selects the per-group relationship).
  chr1_p <- JuliaCall::julia_eval(
    "HSquared.mixed_model_marker_scan(hsq_y, hsq_X, hsq_Z, hsq_prec[\"chr1\"], hsq_markers, hsq_sigma_a2, hsq_sigma_e2).p_values"
  )
  expect_equal(g_loco$p_value[1:2], chr1_p[1:2], tolerance = 1e-10)
  # ... and the chr2 markers differ from the chr1-precision scan.
  expect_false(isTRUE(all.equal(g_loco$p_value[3:4], chr1_p[3:4])))
  # the symmetric positive check: chr2 markers match the chr2-precision scan.
  chr2_p <- JuliaCall::julia_eval(
    "HSquared.mixed_model_marker_scan(hsq_y, hsq_X, hsq_Z, hsq_prec[\"chr2\"], hsq_markers, hsq_sigma_a2, hsq_sigma_e2).p_values"
  )
  expect_equal(g_loco$p_value[3:4], chr2_p[3:4], tolerance = 1e-10)

  # LOCO differs from the whole-pedigree mixed scan and the naive single scan.
  expect_false(isTRUE(all.equal(g_loco$p_value, g$p_value)))
  expect_false(isTRUE(all.equal(g_loco$p_value, g_single$p_value)))
})

test_that("loco gwas() uses ANIMAL-level precisions under a non-square Z", {
  # The dimensional crux (doc 26 §2): the LOCO precision enters the Ainv slot, so
  # it must be (n_animals x n_animals) -- built from ANIMAL-level markers -- while
  # the scan tests RECORD-level markers (Z %*% markers). With one record per
  # animal (Z square) the two are identical and a markers/markers_rec swap would
  # pass undetected. A repeated-records fit makes Z NON-square, so the engine's
  # size(Z,2) == size(precision,1) guard fires on the wrong wiring.
  hs_skip_live_julia()
  testthat::skip_if_not(
    hsquared:::hs_julia_bridge_available(),
    "JuliaCall, Julia, and local HSquared.jl are required for the live gwas scan."
  )

  ped <- hs_sim_pedigree(n_founder = 20, n_per_gen = 30, n_gen = 2, seed = 7)
  n_animals <- nrow(ped)
  # animal-level breeding values by gene-drop (keeps sigma_a2 off the boundary)
  set.seed(7)
  u <- stats::setNames(numeric(n_animals), ped$id)
  for (i in seq_len(n_animals)) {
    s <- ped$sire[i]
    d <- ped$dam[i]
    u[i] <- if (is.na(s)) {
      stats::rnorm(1)
    } else {
      0.5 * (u[[s]] + u[[d]]) + stats::rnorm(1, sd = sqrt(0.5))
    }
  }
  # the youngest generation is measured twice -> more records than animals
  young <- utils::tail(ped$id, 30)
  obs <- c(ped$id, young)
  set.seed(99)
  dat <- data.frame(
    y = as.numeric(u[obs]) + stats::rnorm(length(obs)),
    id = obs
  )

  fit <- hsquared(
    y ~ animal(1 | id, pedigree = ped),
    data = dat,
    family = stats::gaussian(),
    REML = TRUE
  )
  # the design is genuinely non-square (records > animals) with interior sigma_a2
  expect_gt(nrow(fit$payload$Z), ncol(fit$payload$Z))
  vc <- fit$result$variance_components
  expect_gt(vc$estimate[vc$component == "animal"], 1e-4)

  set.seed(3)
  M <- matrix(sample(0:2, n_animals * 4L, replace = TRUE), n_animals, 4L)
  rownames(M) <- ped$id
  grp <- c("chr1", "chr1", "chr2", "chr2")

  # If the wrapper fed record-level markers to loco_relationship_precisions, the
  # precision would be (n_records x n_records) and the engine size guard would
  # throw -> gwas() would error. Reaching the assertions proves animal-level use.
  g_loco <- gwas(
    fit,
    M,
    marker_ids = paste0("m", 1:4),
    method = "loco",
    marker_groups = grp
  )
  expect_s3_class(g_loco, "hs_gwas")
  expect_equal(nrow(g_loco), 4L)
  expect_error(
    gwas(fit, M, method = "single", genome_wide = TRUE),
    "has more than one record",
    fixed = TRUE
  )

  # Parity against a direct engine LOCO scan built from ANIMAL-level precisions
  # (hsq_markers_animal, 80x4) + RECORD-level scan markers (hsq_markers, 110x4).
  loco_p <- JuliaCall::julia_eval(
    "HSquared.loco_mixed_model_marker_scan(hsq_y, hsq_X, hsq_Z, HSquared.loco_relationship_precisions(hsq_markers_animal, hsq_groups), hsq_groups, hsq_markers, hsq_sigma_a2, hsq_sigma_e2).p_values"
  )
  expect_equal(g_loco$p_value, loco_p, tolerance = 1e-10)

  # The wrong wiring (record-level markers -> precisions) genuinely errors under
  # the non-square Z: this is what the square-Z block could not detect.
  expect_error(
    JuliaCall::julia_eval(
      "HSquared.loco_mixed_model_marker_scan(hsq_y, hsq_X, hsq_Z, HSquared.loco_relationship_precisions(hsq_markers, hsq_groups), hsq_groups, hsq_markers, hsq_sigma_a2, hsq_sigma_e2).p_values"
    )
  )
})

test_that("genome-wide calibration metadata: permutation_addone allows NA empirical_type1 with a validation_reference", {
  base <- list(
    calibration_method = "permutation_addone",
    threshold_scale = "lod",
    threshold = 4.5,
    alpha = 0.05,
    empirical_type1 = NA_real_,
    marker_panel_mode = "real_panel",
    scan_method = "single",
    n_replicates = 1000L,
    seed = 42L,
    engine = "HSquared.genome_wide_marker_scan",
    package_version = "0.0.0.9000",
    validation_reference = "HSquared.jl REBUILD gate: type-I 0.0504/0.0542 at alpha=0.05"
  )
  cal <- hsquared:::hs_validate_gwas_calibration_metadata(
    base,
    scan_method = "single"
  )
  expect_true(is.na(cal$empirical_type1))
  expect_identical(cal$calibration_method, "permutation_addone")
  expect_true(nzchar(cal$validation_reference))

  # missing validation_reference -> rejected (the per-dataset rule MUST cite its evidence)
  bad <- base
  bad$validation_reference <- NULL
  expect_error(
    hsquared:::hs_validate_gwas_calibration_metadata(
      bad,
      scan_method = "single"
    ),
    "validation_reference"
  )

  # a non-permutation method still requires a numeric empirical_type1 in [0, 1]
  fixed <- base
  fixed$calibration_method <- "fixed_panel_simulation"
  fixed$empirical_type1 <- NA_real_
  expect_error(
    hsquared:::hs_validate_gwas_calibration_metadata(
      fixed,
      scan_method = "single"
    ),
    "empirical_type1"
  )
})

test_that("gwas(genome_wide = TRUE) is rejected for mixed/loco (validated for single only)", {
  fit <- structure(list(), class = "hsquared_fit")
  # the method guard fires before any fit validation / bridge call
  expect_error(
    gwas(fit, matrix(0, 2, 2), method = "mixed", genome_wide = TRUE),
    "genome_wide.*single"
  )
  expect_error(
    gwas(fit, matrix(0, 2, 2), method = "loco", genome_wide = TRUE),
    "genome_wide.*single"
  )
})

test_that("gwas(genome_wide = TRUE) refuses a non-intercept-only design", {
  # engine-free: the type-I claim is intercept-only (hsquared#308)
  fit <- hs_mock_gwas_fit(n = 4)
  fit$payload$X <- cbind(1, c(0, 1, 0, 1))
  markers <- matrix(0, 4, 2, dimnames = list(letters[1:4], NULL))
  expect_error(
    gwas(fit, markers, method = "single", genome_wide = TRUE),
    "intercept-only"
  )
})

# Live genome-wide-scan fixture with related animals (parents and offspring all
# recorded). The seed decides whether the REML optimum for V_A is interior (4) or
# on the zero boundary (11), so the two live tests below pin it.
hs_live_gwas_fixture <- function(seed) {
  set.seed(seed)
  ped <- data.frame(
    id = c("s1", "s2", "d1", "d2", paste0("a", 1:16)),
    sire = c(NA, NA, NA, NA, rep(c("s1", "s2"), 8)),
    dam = c(NA, NA, NA, NA, rep(c("d1", "d2"), 8))
  )
  n <- nrow(ped)
  bv <- stats::setNames(numeric(n), ped$id)
  for (i in seq_len(n)) {
    s <- ped$sire[i]
    d <- ped$dam[i]
    bv[i] <- if (is.na(s)) {
      stats::rnorm(1)
    } else {
      0.5 * (bv[[s]] + bv[[d]]) + stats::rnorm(1, sd = sqrt(0.5))
    }
  }
  M <- matrix(sample(0:2, n * 4L, replace = TRUE), n, 4L)
  rownames(M) <- ped$id
  # plant a causal effect at marker 2 so a genome-wide hit exists
  dat <- data.frame(
    y = 1 + bv + 0.9 * scale(M[, 2], scale = FALSE)[, 1] + stats::rnorm(n),
    id = ped$id
  )
  fit <- hsquared(
    y ~ animal(1 | id, pedigree = ped),
    data = dat,
    family = stats::gaussian(),
    REML = TRUE
  )
  list(fit = fit, M = M)
}

# genome_wide = TRUE refuses related animals, so the live scan below no longer
# uses the fixture above: it uses 20 unrelated animals with one record each. With
# no relatives the animal and residual variances cannot be estimated apart, so
# they are supplied (Henderson MME) instead of fitted by REML.
hs_live_unrelated_gwas_fixture <- function(
  seed,
  control = hs_supplied_variances(0.5, 0.5)
) {
  set.seed(seed)
  ped <- data.frame(id = paste0("a", 1:20), sire = NA, dam = NA)
  n <- nrow(ped)
  M <- matrix(sample(0:2, n * 4L, replace = TRUE), n, 4L)
  rownames(M) <- ped$id
  # plant a causal effect at marker 2 so a genome-wide hit exists
  dat <- data.frame(
    y = 1 + stats::rnorm(n) + 0.9 * scale(M[, 2], scale = FALSE)[, 1],
    id = ped$id
  )
  fit <- hsquared(
    y ~ animal(1 | id, pedigree = ped),
    data = dat,
    family = stats::gaussian(),
    REML = TRUE,
    control = control
  )
  list(fit = fit, M = M)
}

hs_supplied_variances <- function(sigma_a2, sigma_e2) {
  hs_control(
    engine = "julia",
    engine_control = list(
      target = "henderson_mme",
      variance_components = c(sigma_a2 = sigma_a2, sigma_e2 = sigma_e2)
    )
  )
}

test_that("gwas(genome_wide = TRUE) runs a live genome-wide-calibrated scan", {
  hs_skip_live_julia()
  testthat::skip_if_not(
    hsquared:::hs_julia_bridge_available(),
    "JuliaCall, Julia, and local HSquared.jl are required for the live gwas scan."
  )

  # a real REML fit of related animals is refused (seed 4: interior optimum)
  related <- hs_live_gwas_fixture(4)
  expect_error(
    gwas(related$fit, related$M, method = "single", genome_wide = TRUE),
    "Animals `s1` and `a1` are related in the pedigree",
    fixed = TRUE
  )

  fx <- hs_live_unrelated_gwas_fixture(4)
  fit <- fx$fit
  M <- fx$M

  g <- gwas(
    fit,
    M,
    marker_ids = paste0("m", 1:4),
    method = "single",
    genome_wide = TRUE,
    n_permutations = 300L,
    seed = 42L
  )

  expect_s3_class(g, "hs_gwas")
  expect_true("genome_wide_p" %in% names(g))
  expect_true(all(g$genome_wide_p > 0 & g$genome_wide_p <= 1))
  # genome-wide p is the add-one p of each chisq against the same null:
  # monotone non-increasing in chisq, and never below the floor 1/(nperm+1)
  expect_true(min(g$genome_wide_p) >= 1 / (300 + 1) - 1e-9)
  ord <- order(g$chisq)
  expect_false(is.unsorted(rev(g$genome_wide_p[ord])))
  # the planted causal (top chisq) is the most significant marker
  expect_equal(which.max(g$chisq), which.min(g$genome_wide_p))

  cal <- attr(g, "calibration")
  expect_identical(cal$calibration_method, "permutation_addone")
  expect_true(is.na(cal$empirical_type1))
  expect_identical(cal$threshold_scale, "lod")
  expect_match(
    cal$validation_reference,
    "unrelated animals with one record each",
    fixed = TRUE
  )
  expect_identical(cal$scan_method, "single")
  expect_identical(as.integer(cal$n_replicates), 300L)

  # element-wise parity with a direct engine call (same seed) left in Julia state
  direct_gw <- JuliaCall::julia_eval(
    "collect(Float64, HSquared.genome_wide_marker_scan(hsq_y, hsq_X, hsq_markers; n_permutations = hsq_nperm, alpha = hsq_alpha, sigma_e2 = hsq_sigma_e2, marker_ids = hsq_marker_ids, rng = Random.MersenneTwister(hsq_seed)).genome_wide_p_values)"
  )
  expect_equal(g$genome_wide_p, direct_gw, tolerance = 1e-10)
})

test_that("a default fit of unrelated single records is refused, and supplied variances do not move genome_wide_p", {
  hs_skip_live_julia()
  testthat::skip_if_not(
    hsquared:::hs_julia_bridge_available(),
    "JuliaCall, Julia, and local HSquared.jl are required for the live gwas scan."
  )
  scan <- function(fx, ...) {
    gwas(fx$fit, fx$M, method = "single", n_permutations = 50L, seed = 3L, ...)
  }

  # REML cannot separate the two variances here (?gwas says so)
  default <- suppressWarnings(
    hs_live_unrelated_gwas_fixture(4, control = hs_control())
  )
  expect_identical(
    default$fit$result$diagnostics$optimizer_status,
    "unidentified_ridge"
  )
  expect_error(scan(default, genome_wide = TRUE), "did not converge")

  half <- hs_live_unrelated_gwas_fixture(4)
  most <- hs_live_unrelated_gwas_fixture(
    4,
    control = hs_supplied_variances(0.1, 0.9)
  )
  gw_half <- scan(half, genome_wide = TRUE)
  gw_most <- scan(most, genome_wide = TRUE)
  expect_identical(gw_half$genome_wide_p, gw_most$genome_wide_p)
  # the nominal columns beside it are the plain single scan's, which reads
  # neither supplied variance
  expect_identical(gw_half$chisq, scan(half)$chisq)
  expect_identical(gw_half$bonferroni_p, scan(half)$bonferroni_p)
  expect_identical(gw_half$chisq, gw_most$chisq)
})

test_that("gwas() refuses a live fit whose V_A optimum is on the zero boundary", {
  hs_skip_live_julia()
  testthat::skip_if_not(
    hsquared:::hs_julia_bridge_available(),
    "JuliaCall, Julia, and local HSquared.jl are required for the live gwas scan."
  )

  # Seed 11 puts the REML optimum for V_A on the zero boundary (h2 ~ 1e-19).
  # The engine cannot certify that optimum and reports converged = FALSE, so
  # gwas() must refuse the fit rather than scan with unusable variance
  # components (hsquared#355).
  fx <- hs_live_gwas_fixture(11)

  expect_error(
    gwas(
      fx$fit,
      fx$M,
      marker_ids = paste0("m", 1:4),
      method = "single",
      genome_wide = TRUE,
      n_permutations = 300L,
      seed = 42L
    ),
    regexp = "did not converge"
  )
})

test_that("gwas() refuses a real repeatability fit instead of ignoring its permanent variance", {
  hs_skip_live_julia()
  testthat::skip_if_not(
    hsquared:::hs_julia_bridge_available(),
    "JuliaCall, Julia, and local HSquared.jl are required for the live repeatability fit."
  )
  ped <- hs_sim_pedigree(n_founder = 20, n_per_gen = 20, n_gen = 2, seed = 5)
  set.seed(5)
  obs <- rep(ped$id, each = 3L)
  dat <- data.frame(id = obs, y = stats::rnorm(length(obs)))
  fit <- hsquared(
    y ~ animal(1 | id, pedigree = ped) + permanent(1 | id),
    data = dat,
    family = stats::gaussian(),
    REML = TRUE,
    control = hs_control(
      engine = "julia",
      engine_control = list(target = "repeatability")
    )
  )
  expect_true("permanent" %in% fit$result$variance_components$component)
  M <- matrix(0:2, nrow(ped), 2L, dimnames = list(ped$id, NULL))
  expect_error(
    gwas(fit, M),
    "This fit also has `permanent`, which the scan would ignore",
    fixed = TRUE
  )
})
