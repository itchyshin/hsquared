# Compare the existing Julia panel with an independent PLINK 2 run. Nothing
# here requires the PLINK executable or a network connection.
w77_tool <- testthat::test_path("..", "..", "inst", "tools", "marker_scan_comparator.R")
if (!file.exists(w77_tool)) {
  w77_tool <- system.file("tools", "marker_scan_comparator.R", package = "hsquared",
                          mustWork = TRUE)
}
source(w77_tool, local = TRUE)
w77_dir <- testthat::test_path("fixtures", "genome_wide_scan_parity")
w77_panel <- read_scan_panel(w77_dir)
w77_plink <- read_plink_scan(testthat::test_path(
  "fixtures", "plink2_marker_scan", "scan.y.glm.linear"
))

test_that("the independent regression separates Julia, PLINK and gwas variance scales", {
  panel <- w77_panel
  ref <- scan_reference(panel)
  raw <- read.csv(file.path(w77_dir, "expected_genome_wide_scan_payload.csv"))
  expect_identical(raw$marker_id, colnames(panel$M))
  expect_equal(ref$effect[, 1], raw$effect, ignore_attr = TRUE, tolerance = 1e-12)
  expect_equal(ref$unit_se, raw$standard_error, ignore_attr = TRUE, tolerance = 1e-12)
  expect_equal(ref$ss[, 1], raw$chisq, ignore_attr = TRUE, tolerance = 1e-12)
  expect_equal(ref$effect[, 1] / ref$unit_se, raw$z_score,
               ignore_attr = TRUE, tolerance = 1e-12)
  expect_equal(raw$chisq / (2 * log(10)), raw$lod_score, tolerance = 1e-12)
  expect_equal(scan_wald_p(raw$z_score), raw$p_value, tolerance = 1e-12)
  expect_equal(p.adjust(raw$p_value, "BH"), raw$bh_q_value, tolerance = 1e-12)
  expect_equal(p.adjust(raw$p_value, "bonferroni"), raw$bonferroni_p_value,
               tolerance = 1e-12)
  # The Julia central normal approximation and the independent upper tail.
  exact <- pchisq(ref$ss[, 1], 1, lower.tail = FALSE)
  expect_lt(max(abs(exact - raw$p_value)), 1.5e-7)
  expect_equal(scan_wald_p(0), 1)
  expect_equal(scan_wald_p(c(-9, 9)) / (2 * pnorm(-9)), c(1, 1))
  plink <- check_plink_scan(w77_plink[4:1, ], panel, ref)
  expect_identical(plink$ID, raw$marker_id)
  expect_equal(plink$A1_FREQ[1], 0.625) # ALT can be the major allele
  expect_identical(order(plink$P), c(2L, 4L, 1L, 3L))
  expect_identical(order(ref$table$p_value), order(plink$P))
  expect_gt(plink$P[2], 10 * ref$table$p_value[2])
  expect_false(isTRUE(all.equal(ref$table$se, raw$standard_error)))
  for (j in seq_len(ncol(panel$M))) {
    fit <- summary(lm(panel$y ~ panel$M[, j]))
    expect_equal(ref$table$se[j], unname(fit$coefficients[2, 2]), tolerance = 1e-12)
    expect_equal(ref$table$z[j], unname(fit$coefficients[2, 3]), tolerance = 1e-12)
  }
})

test_that("panel joins use exact IDs and protect allele dosage", {
  ph <- read.csv(file.path(w77_dir, "phenotypes.csv"))
  mk <- read.csv(file.path(w77_dir, "markers.csv"))
  expect_identical(scan_panel(ph, mk[24:1, ]), w77_panel)
  expect_error(scan_panel(setNames(ph, c("id", "y_old")), mk), "columns")
  expect_error(scan_panel(setNames(ph[c("id", "y", "y")], c("id", "y", "y")), mk),
               "columns")
  expect_error(scan_panel(ph, setNames(mk, c("id2", names(mk)[-1]))), "columns")
  expect_error(scan_panel(ph, mk[-1, ]), "id")
  expect_error(scan_panel(ph, rbind(mk, mk[1, ])), "id")
  expect_error(scan_panel(transform(ph, id = rev(mk$id)[1]), mk), "id")
  expect_error(scan_panel(ph, transform(mk, id = paste0(id, "x"))), "id")
  expect_error(scan_panel(ph, transform(mk, m1 = 0.5)), "dosage")
  expect_error(scan_panel(ph, transform(mk, m1 = NA_real_)), "dosage")
  expect_error(scan_panel(ph, transform(mk, m2 = 1)), "constant")
  expect_error(scan_panel(transform(ph, y = Inf), mk), "phenotype")
  expect_error(scan_reference(scan_panel(transform(ph, y = mk$m1), mk)), "residual")
  names(mk)[3] <- names(mk)[2]
  expect_error(scan_panel(ph, mk), "marker")
})

test_that("PLINK comparisons reject wrong alleles, sample sets and silent row loss", {
  ref <- scan_reference(w77_panel)
  check <- function(x) check_plink_scan(x, w77_panel, ref)
  tab <- w77_plink
  expect_error(check(tab[-1, ]), "ID")
  expect_error(check(rbind(tab, tab[1, ])), "ID")
  expect_error(check(transform(tab, ID = paste0(ID, "x"))), "ID")
  expect_error(check(transform(tab, POS = rev(POS))), "POS")
  expect_error(check(transform(tab, OMITTED = "C")), "OMITTED")
  expect_error(check(transform(tab, REF = "G")), "REF")
  expect_error(check(transform(tab, A1 = "A")), "A1")
  expect_error(check(transform(tab, TEST = "DOM")), "TEST")
  expect_error(check(transform(tab, ERRCODE = "CONST_ALLELE")), "ERRCODE")
  expect_error(check(transform(tab, OBS_CT = 23)), "OBS_CT")
  expect_error(check(transform(tab, A1_FREQ = 1 - A1_FREQ)), "A1_FREQ")
  expect_error(check(transform(tab, BETA = -BETA)), "BETA")
  expect_error(check(transform(tab, SE = ref$unit_se)), "SE")
  expect_error(check(transform(tab, T_STAT = rev(T_STAT))), "T_STAT")
  expect_error(check(transform(tab, P = ref$table$p_value)), "P")
  expect_error(check(transform(tab, P = NA_real_)), "P")
  expect_error(check(tab[names(tab) != "P"]), "missing")
})

test_that("permutations use competing marker maxima, include ties and count the observation", {
  # At alpha = .5 the type-7 display cutoff is 4, but the add-one p
  # for the first marker is 3/4. Equality counts against the marker.
  ss <- rbind(m1 = c(4, 1, 4, 3), m2 = c(7, 2, 2, 5))
  cal <- scan_calibration(ss, total = 10, df = 4, alpha = 0.5)
  expect_equal(cal$maxima, c(2, 4, 5))
  expect_equal(cal$p, c(3 / 4, 1 / 4))
  expect_equal(cal$threshold, (4 * 4 / (10 - 4)) / (2 * log(10)))
  expect_equal(scan_calibration(ss * 7, 70, 4, 0.5)$p, cal$p)
  # Interpolate on the engine scale *before* the nonlinear change of units.
  between <- scan_calibration(ss, 10, 4, 0.25)
  expect_equal(between$threshold, (4 * 4.5 / 5.5) / (2 * log(10)))
  expect_error(scan_calibration(ss[, 1, drop = FALSE], 10, 4, 0.5), "permutation")
  expect_error(scan_calibration(ss, 10, 4, 1), "alpha")
  expect_error(scan_reference(w77_panel, matrix(1, 24, 1)), "permutation")
  expect_error(scan_reference(w77_panel, matrix(1:23, 23, 1)), "permutation")
})

test_that("a partial bridge payload cannot pass as a permutation comparison", {
  ref <- scan_reference(w77_panel, cbind(24:1, c(2:24, 1)))
  scan <- ref$table
  scan$genome_wide_p <- ref$calibration$p
  attr(scan, "calibration") <- list(
    threshold_scale = "lod", threshold = ref$calibration$threshold,
    n_replicates = 2L, seed = 20264200L, alpha = 0.05,
    calibration_method = "permutation_addone", marker_panel_mode = "fixed",
    scan_method = "single"
  )
  expect_silent(check_scan_bridge(scan, ref))
  expect_error(check_scan_bridge(scan, scan_reference(w77_panel)), "permutation")
  broken <- scan
  attr(broken, "calibration")$n_replicates <- 3L
  expect_error(check_scan_bridge(broken, ref), "n_replicates")
  broken <- scan
  names(broken)[1] <- "marker_old"
  expect_error(check_scan_bridge(broken, ref), "marker")
  broken <- scan
  attr(broken, "calibration")$threshold <- NULL
  expect_error(check_scan_bridge(broken, ref), "threshold")
})

test_that("per-marker tests are invariant to units, allele flips and row order", {
  panel <- w77_panel
  orders <- cbind(24:1, c(5:24, 1:4), c(1:10, 24:11))
  ref <- scan_reference(panel, orders)
  scaled <- panel
  scaled$y <- 4 - 3 * panel$y
  scaled$M[, "m2"] <- 2 - panel$M[, "m2"]
  alt <- scan_reference(scaled, orders)
  expect_equal(alt$effect, ref$effect * c(-3, 3, -3, -3), tolerance = 1e-12)
  expect_equal(alt$se, ref$se * 3, tolerance = 1e-12)
  expect_equal(alt$ss, ref$ss * 9, tolerance = 1e-12)
  expect_equal(alt$table$lod, ref$table$lod, tolerance = 1e-12)
  for (k in seq_len(ncol(orders))) {
    for (j in seq_len(ncol(panel$M))) {
      y <- panel$y[orders[, k]]
      fit <- lm(y ~ panel$M[, j])
      expect_equal(ref$ss[j, k + 1], sum((fitted(fit) - mean(y))^2), tolerance = 1e-12)
    }
  }
  one <- panel
  one$M <- panel$M[, 2, drop = FALSE]
  expect_equal(scan_reference(one, orders)$ss, ref$ss[2, , drop = FALSE])
})

test_that("live single-marker output matches the external panel and replayed null", {
  hs_require_bridge("PLINK marker scan replay")
  panel <- w77_panel
  scan <- scan_bridge(panel)
  ref <- scan_reference(panel, scan_orders(nrow(panel$M)))
  # Repeat the engine call on the bridge inputs to expose all 300 maxima,
  # which are deliberately absent from the public gwas() table.
  maxima <- JuliaCall::julia_eval(paste(
    "HSquared.genome_wide_marker_scan(hsq_y, hsq_X, hsq_markers;",
    "sigma_e2 = 1.0, n_permutations = 300,",
    "rng = Random.MersenneTwister(20264200)).null_max"
  ))
  expect_equal(maxima, ref$calibration$maxima, tolerance = 1e-10)
  expect_identical(scan$marker, ref$table$marker)
  for (field in setdiff(names(ref$table), "marker")) {
    expect_equal(scan[[field]], ref$table[[field]], tolerance = 1e-10, info = field)
  }
  expect_equal(scan$genome_wide_p, ref$calibration$p, tolerance = 1e-14)
  cal <- attr(scan, "calibration")
  expect_identical(cal$threshold_scale, "lod")
  expect_equal(cal$threshold, ref$calibration$threshold, tolerance = 1e-10)
  expect_equal(cal$n_replicates, 300L)
  expect_equal(cal$seed, 20264200L)
  expect_identical(scan$marker[which.min(scan$p_value)], "m2")
  expect_silent(check_scan_bridge(scan, ref))
  broken <- scan
  broken$genome_wide_p[1] <- 0
  expect_error(check_scan_bridge(broken, ref), "genome_wide_p")
  broken <- scan
  attr(broken, "calibration")$threshold <- 2 * cal$threshold
  expect_error(check_scan_bridge(broken, ref), "threshold")
})

test_that("VCF hard calls and phenotype columns preserve ALT dosage and sample identity", {
  panel <- w77_panel
  orders <- cbind(24:1, c(5:24, 1:4))
  ref <- scan_reference(panel, orders)
  path <- tempfile("panel with spaces ")
  dir.create(path)
  on.exit(unlink(path, recursive = TRUE), add = TRUE)
  write_plink_panel(panel, ref, path)
  vcf <- read.delim(file.path(path, "panel.vcf"), skip = 3L, check.names = FALSE)
  ph <- read.delim(file.path(path, "panel.tsv"), check.names = FALSE)
  expect_identical(names(vcf)[-(1:9)], rownames(panel$M))
  expect_identical(ph[["#IID"]], rownames(panel$M))
  expect_identical(vcf$ID, colnames(panel$M))
  expect_true(all(vcf$REF == "A" & vcf$ALT == "C" & vcf$FORMAT == "GT"))
  calls <- as.matrix(vcf[, -(1:9)])
  expect_equal(t(matrix(match(calls, c("0/0", "0/1", "1/1")) - 1L, nrow(calls))),
               unname(panel$M))
  expect_equal(as.matrix(ph[, -1]), ref$Y, tolerance = 1e-14)
  expect_error(run_plink_scan(panel, ref, file.path(path, "absent")), "PLINK")
})

test_that("PLINK t statistics map back to the same max test and display threshold", {
  panel <- w77_panel
  orders <- cbind(24:1, c(5:24, 1:4), c(1:10, 24:11))
  ref <- scan_reference(panel, orders)
  plink <- ref$t_stat
  plink[, 1] <- w77_plink$T_STAT
  replay <- plink_calibration(plink, panel)
  expect_equal(replay$p, ref$calibration$p)
  expect_equal(replay$maxima, ref$calibration$maxima, tolerance = 1e-12)
  expect_equal(replay$threshold, ref$calibration$threshold, tolerance = 1e-12)
  expect_false(isTRUE(all.equal(replay$threshold,
                                quantile(replay$maxima, 0.95, names = FALSE) / (2 * log(10)))))
})
