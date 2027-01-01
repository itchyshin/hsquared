source(system.file("tools", "genomic_comparator.R", package = "hsquared"),
       local = TRUE)

w73_fixture <- function() {
  testthat::test_path("fixtures", "genomic_gblup_snpblup_target")
}

# Rewrite only the specified tables, keeping both axes of square matrices.
w73_fixture_with <- function(...) {
  dir <- tempfile("genomic-")
  dir.create(dir)
  file.copy(list.files(w73_fixture(), pattern = "[.]csv$", full.names = TRUE), dir)
  changes <- list(...)
  for (name in names(changes)) {
    path <- file.path(dir, paste0(name, ".csv"))
    tab <- utils::read.csv(path, check.names = FALSE, colClasses = "character")
    utils::write.csv(changes[[name]](tab), path, row.names = FALSE)
  }
  dir
}

test_that("both supplied-variance solves recover the labelled Julia target", {
  x <- genomic_target(w73_fixture())
  expect_equal(x$k, 2.825)
  expect_equal(x$sigma_g2, 2)
  expect_equal(x$sigma_e2, 1)
  expect_equal(x$lambda, 0.5)
  expect_false(isTRUE(all.equal(x$p, colMeans(x$M) / 2)))
  ref <- genomic_reference(x)
  expect_equal(ref$beta, 10.433489187842572, tolerance = 1e-12)
  expect_equal(ref$gblup, x$gblup, tolerance = 1e-12)
  expect_equal(ref$snp_blup, x$snp_blup, tolerance = 1e-12)
  expect_equal(ref$effects, x$effects, tolerance = 1e-12)
  expect_equal(ref$gblup, ref$snp_blup, tolerance = 1e-12)
  expect_equal(names(ref$effects), colnames(x$M))
  expect_equal(names(ref$gblup), names(x$y))
  expect_lt(max(ref$errors), 1e-12)
})

test_that("genomic comparison aligns every input independently by key", {
  dir <- w73_fixture_with(
    phenotypes = function(d) d[c(2, 4, 1, 3), ],
    markers = function(d) d[c(4, 1, 3, 2), c(1, 7, 4, 3, 6, 5, 2)],
    allele_frequencies = function(d) d[6:1, ],
    expected_genomic_relationship = function(d) d[4:1, c(1, 4, 5, 2, 3)],
    expected_genomic_precision = function(d) d[c(2, 1, 4, 3), c(1, 3, 4, 5, 2)],
    expected_marker_effects = function(d) d[c(2, 6, 1, 4, 5, 3), ],
    expected_gebv = function(d) d[c(3, 2, 1, 4), ],
    expected_metadata = function(d) d[8:1, ]
  )
  x <- genomic_target(dir)
  y <- genomic_target(w73_fixture())
  ref <- genomic_reference(x)
  expect_equal(ref$effects[names(y$effects)], y$effects, tolerance = 1e-12)
  expect_equal(ref$gblup[names(y$y)], y$gblup, tolerance = 1e-12)
  expect_equal(x$G[names(y$y), names(y$y)], y$G)
  expect_equal(x$p[names(y$p)], y$p)
})

test_that("the frequency panel changes construction only, never the fit sample", {
  x <- genomic_target(w73_fixture())
  panel <- genomic_frequency_panel(x)
  expect_equal(panel[rownames(x$M), ], x$M)
  expect_true(all(panel %in% 0:2))
  expect_equal(colMeans(panel) / 2, x$p)
  expect_equal(nrow(panel), 10L)
  expect_length(x$y, 4L)
  x$p[1] <- 0.301
  expect_error(genomic_frequency_panel(x), "frequencies")
})

test_that("ambiguous, incomplete and non-finite genomic tables fail before solving", {
  bad <- function(...) genomic_target(w73_fixture_with(...))
  expect_error(bad(phenotypes = function(d) d[c(1, 1, 3, 4), ]), "phenotypes")
  expect_error(bad(markers = function(d) d[-1, ]), "markers")
  expect_error(bad(markers = function(d) {
    names(d)[3] <- names(d)[2]
    d
  }), "markers")
  expect_error(bad(allele_frequencies = function(d) d[-6, ]), "allele_frequencies")
  expect_error(bad(expected_genomic_relationship = function(d) {
    names(d)[2] <- "unknown"
    d
  }), "expected_genomic_relationship")
  expect_error(bad(expected_gebv = function(d) transform(d, id = "")), "expected_gebv")
  expect_error(bad(expected_marker_effects = function(d) d[c(1:6, 2), ]),
               "expected_marker_effects")
  expect_error(bad(markers = function(d) transform(d, m2 = 3)), "dosage")
  expect_error(bad(phenotypes = function(d) transform(d, y = Inf)), "phenotypes")
  expect_error(bad(allele_frequencies = function(d) transform(d, frequency = -0.2)),
               "frequency")
  expect_error(bad(expected_beta = function(d) transform(d, effect = "x")), "Intercept")
  expect_error(bad(expected_metadata = function(d) d[-1, ]), "sigma_g2")
  expect_error(bad(expected_metadata = function(d) d[c(1:8, 2), ]), "expected_metadata")
  expect_error(bad(expected_metadata = function(d) {
    d$value[d$key == "sigma_e2"] <- "0"
    d
  }), "sigma_e2")
  expect_error(bad(expected_metadata = function(d) {
    d$value[match(c("sigma_g2", "sigma_e2"), d$key)] <- c("4", "2")
    d
  }), "sigma_g2")
  expect_error(bad(expected_metadata = function(d) {
    d$value[d$key == "gblup_snp_blup_max_abs_gebv_diff"] <- "1"
    d
  }), "discrepancy")
  dir <- w73_fixture_with()
  path <- file.path(dir, "phenotypes.csv")
  lines <- readLines(path)
  writeLines(c(lines[1], paste0(1:4, ",", lines[-1])), path)
  expect_error(genomic_target(dir), "phenotypes")
})

test_that("the genomic comparison rejects stale numerical targets, even at cor = 1", {
  check <- function(...) genomic_reference(genomic_target(w73_fixture_with(...)))
  expect_error(check(expected_metadata = function(d) {
    d$value[d$key == "k"] <- "1"
    d
  }), "scale")
  expect_error(check(expected_genomic_precision = function(d) {
    d[1, 2] <- "0"
    d
  }), "precision")
  expect_error(check(expected_genomic_relationship = function(d) {
    d[2, 4] <- "0"
    d
  }), "relationship")
  expect_error(check(expected_beta = function(d) transform(d, value = 11)), "intercept")
  expect_error(check(expected_gebv = function(d) {
    d$gblup <- 2 * as.numeric(d$gblup)
    d
  }), "GBLUP")
  expect_error(check(expected_gebv = function(d) {
    d$snp_blup <- as.numeric(d$snp_blup) + 1
    d
  }), "SNP-BLUP")

  # Six effects map to four breeding values. A null-space perturbation cannot
  # be detected by a GEBV-only test, even with zero correlation error.
  x <- genomic_target(w73_fixture())
  delta <- qr.Q(qr(t(x$W)), complete = TRUE)[, 5] / 10
  expect_lt(max(abs(x$W %*% delta)), 1e-14)
  expect_error(check(expected_marker_effects = function(d) {
    d$effect <- as.numeric(d$effect) + delta
    d
  }), "marker effects")
})

test_that("prediction comparisons validate labels, both intercepts and both routes", {
  x <- genomic_target(w73_fixture())
  compare <- function(g = x$gblup, a = x$effects, beta = x$beta) {
    genomic_predictions(x, x$G, x$beta, g, beta, a)
  }
  expect_equal(compare(rev(x$gblup), rev(x$effects))$effects, x$effects)
  expect_error(compare(unname(x$gblup)), "labels")
  expect_error(compare(a = x$effects[-1]), "dimensions")
  expect_error(compare(a = replace(x$effects, 2, NA_real_)), "values")
  expect_error(compare(beta = 0), "SNP-BLUP intercept")
  expect_error(compare(2 * x$gblup), "GBLUP maximum")
  expect_error(compare(x$gblup + 5e-7), "GBLUP vs SNP-BLUP")
})

# rrBLUP belongs to the standalone study. Opt in for an external run without
# making it a package dependency or introducing a permanent suite skip.
if (identical(Sys.getenv("HSQUARED_TEST_RRBLUP"), "true")) {
  test_that("rrBLUP independently reconstructs G and matches both penalties", {
    x <- genomic_target(w73_fixture_with(
      markers = function(d) d[4:1, c(1, 7:2)],
      phenotypes = function(d) d[c(2, 4, 1, 3), ]
    ))
    rr <- genomic_rrblup(x)
    expect_equal(rr$ratios, c(genomic = 0.5, marker = 1.4125), tolerance = 1e-10)
    expect_equal(rr$effects, x$effects, tolerance = 1e-10)
    expect_equal(rr$gblup, x$gblup, tolerance = 1e-10)
    expect_equal(rr$snp_blup, x$snp_blup, tolerance = 1e-10)
    expect_lt(max(rr$errors), 1e-10)
    x$lambda <- 1
    expect_error(genomic_rrblup(x), "intercept|GBLUP")
  })
}

test_that("the public SNP-BLUP bridge preserves marker scale and centring [live]", {
  hs_require_bridge("Genomic supplied-variance parity")
  x <- genomic_target(w73_fixture())
  # The R formula route centres at sample frequencies. Preserve the marker
  # prior variance sigma_g2 / k and absorb the constant shift into the intercept.
  M <- x$M[c(2, 1, 4, 3), c(5, 1, 3, 4, 2, 6)]
  dat <- data.frame(id = names(x$y), y = unname(x$y))[c(3, 2, 4, 1), ]
  p <- colMeans(M) / 2
  k <- 2 * sum(p * (1 - p))
  shift <- sum(2 * (p - x$p[names(p)]) * x$effects[names(p)])
  expect_gt(abs(shift), 0.05)
  expect_gt(abs(k - x$k), 0.1)
  fit <- hsquared(
    y ~ genomic(1 | id, markers = M),
    data = dat,
    family = stats::gaussian(),
    control = hs_control(
      engine = "julia",
      engine_control = list(
        target = "snp_blup",
        variance_components = c(sigma_g2 = x$sigma_g2 * k / x$k, sigma_e2 = x$sigma_e2)
      )
    )
  )
  me <- marker_effects(fit)
  bv <- breeding_values(fit)
  vc <- variance_components(fit)
  expect_equal(
    stats::setNames(vc$estimate, vc$component),
    c(genomic = x$sigma_g2 * k / x$k, residual = x$sigma_e2)
  )
  diagnostics <- fit_diagnostics(fit)
  expect_equal(
    diagnostics$value[diagnostics$metric == "variance_components_source"],
    "supplied"
  )
  expect_identical(me$marker, colnames(M))
  expect_identical(bv$id, rownames(M))
  expect_equal(me$effect, unname(x$effects[me$marker]), tolerance = 1e-10)
  expect_equal(bv$value, unname(x$snp_blup[bv$id]) - shift, tolerance = 1e-10)
  expect_equal(unname(fixef(fit)), x$beta + shift, tolerance = 1e-10)
  expect_equal(as.numeric(stats::fitted(fit)), x$beta + unname(x$gblup[dat$id]),
               tolerance = 1e-10)
})
