# One animal-level panel. Mixed and LOCO scans use repeated records, full
# siblings and an unrecorded parent. Only unrelated founders enter permutations.
w65_gwas_data <- function(unrelated = FALSE) {
  ids <- letters[1:8]
  M <- cbind(
    ma = c(2, 0, 0, 1, 0, 1, 2, 1),
    mb = c(0, 1, 2, 2, 1, 0, 1, 2),
    mc = c(1, 0, 0, 1, 2, 0, 2, 0),
    md = c(0, 1, 0, 2, 1, 2, 2, 0)
  )
  rownames(M) <- ids
  sire <- dam <- rep(NA_character_, 8)
  A <- diag(8)
  if (unrelated) {
    records <- c(4, 6, 1, 3, 2, 8, 5, 7)
    X <- matrix(1, 8, 1)
  } else {
    sire[3:5] <- "a"
    dam[3:5] <- "b"
    A[1:2, 3:5] <- A[3:5, 1:2] <- A[3:5, 3:5] <- 0.5
    diag(A) <- 1
    records <- c(4, 6, 1, 3, 8, 4, 5, 7, 3, 6, 5, 8)
    X <- cbind(intercept = 1, x = seq_along(records))
  }
  n <- length(records)
  Z <- Matrix::sparseMatrix(i = seq_len(n), j = records, x = 1, dims = c(n, 8))
  fit <- hsquared:::hs_new_fit(
    spec = list(
      method = "REML", target = "henderson_mme",
      family = list(family = "gaussian", link = "identity")
    ),
    payload = list(
      y = c(1, 5, 2, 7, 0, 4, 2, 8, 6, 4, 7, 3)[seq_len(n)],
      X = X, Z = Z, pedigree = list(id = ids, sire = sire, dam = dam)
    ),
    result = list(variance_components = data.frame(
      component = c("residual", "animal"), estimate = c(0.8, 0.6)
    ))
  )
  list(fit = fit, M = M, A = A, groups = c("B", "A", "B", "A"))
}

w65_scan <- function(d, method, ...) {
  gwas(
    d$fit, d$M[c(8, 3, 6, 2, 7, 4, 1, 5), , drop = FALSE],
    method = method, marker_groups = if (method == "loco") d$groups, ...
  )
}

# Direct GLS with a separate augmented design per marker. The LOCO ridge
# belongs on the animal relationship, before projecting to record space.
w65_gls <- function(d, method) {
  p <- d$fit$payload
  Z <- as.matrix(p$Z)
  n <- length(p$y)
  vapply(seq_len(ncol(d$M)), function(j) {
    dosage <- Z %*% d$M[, j]
    D <- cbind(p$X, dosage - mean(dosage))
    if (method == "single") {
      V <- diag(sum(stats::lm.fit(D, p$y)$residuals^2) / (n - ncol(D)), n)
    } else {
      K <- d$A
      if (method == "loco") {
        other <- d$M[, d$groups != d$groups[j], drop = FALSE]
        f <- colMeans(other) / 2
        W <- sweep(other, 2, 2 * f)
        K <- tcrossprod(W) / sum(2 * f * (1 - f)) + diag(0.01, nrow(W))
      }
      V <- 0.6 * Z %*% K %*% t(Z) + diag(0.8, n)
    }
    C <- solve(crossprod(D, solve(V, D)))
    b <- C %*% crossprod(D, solve(V, p$y))
    k <- ncol(D)
    c(effect = b[k, 1], se = sqrt(C[k, k]))
  }, numeric(2))
}

test_that("GWAS effect units and Wald statistics survive a change of trait units [live]", {
  hs_require_bridge()
  d <- w65_gwas_data()
  for (method in c("mixed", "loco", "single")) {
    ref <- w65_gls(d, method)
    z <- ref[1, ] / ref[2, ]
    for (s in c(1, 1e6, 1e-6)) {
      scaled <- d
      scaled$fit$payload$y <- d$fit$payload$y * s
      scaled$fit$result$variance_components$estimate <- c(0.8, 0.6) * s^2
      g <- w65_scan(scaled, method)
      expect_identical(g$marker, colnames(d$M))
      expect_equal(g$effect / s, ref[1, ], tolerance = 1e-10)
      expect_equal(g$se / s, ref[2, ], tolerance = 1e-10)
      expect_equal(g$z, z, tolerance = 1e-10)
      expect_equal(g$chisq, z^2, tolerance = 1e-10)
      expect_equal(lod_scores(g)$lod, z^2 / (2 * log(10)), tolerance = 1e-10)
      # The engine uses an approximation in the centre of the normal CDF.
      expect_lt(max(abs(g$p_value - 2 * stats::pnorm(-abs(z)))), 2e-7)
      expect_equal(g$bonferroni_p, stats::p.adjust(g$p_value, "bonferroni"))
      expect_equal(g$bh_qvalue, stats::p.adjust(g$p_value, "BH"))
    }
  }
})

test_that("marker labels and dosages are checked before Julia sees the panel", {
  testthat::local_mocked_bindings(
    hs_julia_bridge_available = function(...) FALSE, .package = "hsquared"
  )
  d <- w65_gwas_data()
  for (bad in list(NA_character_, "", "  ")) {
    ids <- c("one", bad, "three", "four")
    expect_error(w65_scan(d, "mixed", marker_ids = ids), "marker_ids")
    colnames(d$M) <- ids
    expect_error(w65_scan(d, "single"), "colnames")
    expect_error(w65_scan(d, "single", marker_ids = 1:4), "requires Julia")
  }
  for (bad in c(-0.01, 2.01)) {
    d$M[2, 1] <- bad # unrecorded parent
    expect_error(w65_scan(d, "loco", marker_ids = 1:4), "dosages in \\[0, 2\\]")
  }
})

w65_scan_payload <- function() {
  x <- utils::read.csv(testthat::test_path(
    "fixtures", "marker_scan_parity", "expected_marker_scan_payload.csv"
  ))
  list(
    n_markers = nrow(x), marker_ids = x$marker_id, effects = x$effect,
    standard_errors = x$standard_error, z_scores = x$z_score, chisq = x$chisq,
    p_values = x$p_value, bonferroni_p_values = x$bonferroni_p_value,
    bh_q_values = x$bh_q_value, lod_scores = x$lod_score
  )
}

test_that("Julia scan fields must identify exactly one statistic per marker", {
  normalize <- hsquared:::hs_normalize_gwas_result
  raw <- w65_scan_payload()
  g <- normalize(raw)
  expect_equal(g$bonferroni_p, raw$bonferroni_p_values)
  expect_equal(g$bh_qvalue, raw$bh_q_values)
  expect_equal(lod_scores(g)$lod, raw$lod_scores)
  for (field in setdiff(names(raw), "n_markers")) {
    bad <- raw
    bad[[field]] <- bad[[field]][1]
    expect_error(normalize(bad), "marker")
    bad[[field]] <- NULL
    expect_error(normalize(bad), "marker")
  }
  for (field in c("effects", "standard_errors", "z_scores", "chisq", "lod_scores")) {
    bad <- raw
    bad[[field]][2] <- Inf
    expect_error(normalize(bad), field)
  }
  for (field in c("p_values", "bonferroni_p_values", "bh_q_values")) {
    bad <- raw
    bad[[field]][2] <- 1.5
    expect_error(normalize(bad), field)
  }
  bad <- raw
  bad$n_markers <- 2
  expect_error(normalize(bad), "n_markers")
  bad <- raw
  bad$standard_errors[1] <- 0
  expect_error(normalize(bad), "standard_errors")
  bad <- raw
  bad$genome_wide_p_values <- c(0.1, 0.5, 1)
  expect_error(normalize(bad, method = "single"), "calibration")
})

test_that("shifting a covariate with an intercept leaves every Wald test unchanged [live]", {
  hs_require_bridge()
  d <- w65_gwas_data()
  shifted <- d
  shifted$fit$payload$X[, 2] <- d$fit$payload$X[, 2] + 1e7
  for (method in c("loco", "single", "mixed")) {
    expect_equal(
      gwas_table(w65_scan(shifted, method)), gwas_table(w65_scan(d, method)),
      tolerance = 1e-10
    )
  }
})

test_that("without an intercept the fixed design retains its original origin [live]", {
  hs_require_bridge()
  d <- w65_gwas_data()
  d$fit$payload$X <- cbind(x = 1:12, group = rep(c(0, 1), 6))
  for (method in c("mixed", "single", "loco")) {
    ref <- w65_gls(d, method)
    g <- w65_scan(d, method)
    expect_equal(g$effect, ref[1, ], tolerance = 1e-10)
    expect_equal(g$se, ref[2, ], tolerance = 1e-10)
  }
})

# Give Julia the original fixed design, animal-level markers, and pedigree.
# Reusing the bridge's projected marker matrix would hide ordering errors.
w65_compare_julia <- function(d, method, genome_wide = FALSE) {
  g <- w65_scan(d, method, genome_wide = genome_wide, n_permutations = 39L, seed = 17L)
  p <- d$fit$payload
  parent <- function(x) ifelse(is.na(x), "0", x)
  JuliaCall::julia_assign("w65_M", d$M)
  JuliaCall::julia_assign("w65_y", p$y)
  JuliaCall::julia_assign("w65_X", p$X)
  JuliaCall::julia_assign("w65_Z", as.matrix(p$Z))
  JuliaCall::julia_assign("w65_ids", p$pedigree$id)
  JuliaCall::julia_assign("w65_sire", parent(p$pedigree$sire))
  JuliaCall::julia_assign("w65_dam", parent(p$pedigree$dam))
  JuliaCall::julia_assign("w65_method", method)
  JuliaCall::julia_assign("w65_groups", d$groups)
  JuliaCall::julia_assign("w65_gw", genome_wide)
  JuliaCall::julia_command(paste(
    "w65_f = (y=w65_y, X=w65_X, Z=w65_Z, ids=w65_ids,",
    'sire=w65_sire, dam=w65_dam, components=["animal","residual"],',
    "estimates=[0.6,0.8]);",
    "w65_g = HSquared.gwas(w65_f, w65_M; rownames=w65_ids,",
    'colnames=["ma","mb","mc","md"], method=w65_method,',
    'marker_groups=w65_method=="loco" ? w65_groups : nothing,',
    "genome_wide=w65_gw, n_permutations=39, seed=17);"
  ))
  direct <- JuliaCall::julia_eval(
    "Dict(string(k)=>v for (k,v) in pairs(w65_g.columns))"
  )
  expect_setequal(names(g), names(direct))
  for (field in names(g)) {
    expect_equal(g[[field]], direct[[field]], tolerance = 1e-11)
  }
  g
}

test_that("reordered animal markers match public Julia gwas on all three routes [live]", {
  hs_require_bridge()
  d <- w65_gwas_data()
  for (method in c("mixed", "loco", "single")) {
    w65_compare_julia(d, method)
  }
})

test_that("the add-one null and displayed LOD threshold match public Julia gwas [live]", {
  hs_require_bridge()
  g <- w65_compare_julia(w65_gwas_data(unrelated = TRUE), "single", TRUE)
  cal <- attr(g, "calibration")
  expect_equal(cal$threshold, JuliaCall::julia_eval("w65_g.calibration.threshold"),
    tolerance = 1e-11
  )
  expect_identical(cal$n_replicates, 39L)
  expect_identical(cal$seed, 17L)
  expect_identical(attr(lod_scores(g), "calibration"), cal)
  expect_identical(attr(gwas_table(g), "calibration"), cal)
  expect_true(all(g$genome_wide_p %in% ((1:40) / 40)))
})

test_that("permutation results must describe the requested markers and add-one test", {
  ids <- c("a", "b")
  raw <- list(
    marker_ids = ids, chisq = c(2, 1), genome_wide_p_values = c(1 / 40, 1),
    genome_wide_threshold = 1.5, alpha = 0.05, n_permutations = 39L,
    calibration_method = "permutation_addone", marker_panel_mode = "fixed"
  )
  calibration <- function(x) {
    hsquared:::hs_gwas_genome_wide_calibration(x, 39L, 17L, ids)
  }
  expect_identical(calibration(raw)$n_replicates, 39L)
  changes <- list(
    marker_ids = rev(ids), chisq = 1, chisq = c(-1, 2),
    genome_wide_p_values = 1, genome_wide_p_values = c(0.51, 1),
    genome_wide_p_values = c(0, 1), genome_wide_p_values = c(NA, 1),
    n_permutations = 40L, alpha = 0.01, calibration_method = "other",
    marker_panel_mode = "fresh"
  )
  for (i in seq_along(changes)) {
    bad <- raw
    field <- names(changes)[i]
    bad[[field]] <- changes[[i]]
    expect_error(calibration(bad), field)
    bad[[field]] <- NULL
    expect_error(calibration(bad), field)
  }
  expect_error(
    hsquared:::hs_normalize_gwas_result(w65_scan_payload(), marker_ids = ids),
    "marker order"
  )
})

test_that("invalid variance scales do not reach GLS", {
  testthat::local_mocked_bindings(
    hs_julia_bridge_available = function(...) FALSE, .package = "hsquared"
  )
  d <- w65_gwas_data()
  for (bad in list(c(0, 1), c(1, -1), c(Inf, 1), c(1, NA_real_))) {
    d$fit$result$variance_components$estimate <- bad
    expect_error(w65_scan(d, "mixed"), "variances")
    expect_error(w65_scan(d, "loco"), "variances")
    expect_error(w65_scan(d, "single"), "requires Julia")
  }
  d$fit$result$variance_components$estimate <- c(1, 0)
  expect_error(w65_scan(d, "mixed"), "requires Julia")
})
