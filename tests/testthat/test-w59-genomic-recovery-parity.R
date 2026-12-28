script <- "v07_genomic_recovery_recompute.R"
checker <- system.file("tools", script, package = "hsquared")
if (!nzchar(checker)) {
  checker <- testthat::test_path("..", "..", "inst", "tools", script)
}
source(checker, local = TRUE)

# HSquared.jl 19ffdc3727e43852d1a5e077b82f6f76f18d9598, Julia 1.13.5.
# expected.csv contains the two summarize_mode tables from
# sim/phase2_v07_genomic_activation_recovery.jl, joined and converted from
# tabs to commas. Fixed inputs below replace fits and campaign environment
# checks. No simulation, engine validation or recovery claim is involved.
w59_expected <- function(tier) {
  path <- testthat::test_path("fixtures", "w59_genomic_recovery", "expected.csv")
  rows <- utils::read.csv(path, stringsAsFactors = FALSE)
  rows[rows$tier == tier, ]
}

w59_rows <- function(tier) {
  pilot <- tier == "pilot"
  i <- if (pilot) rep(1:9, each = 48) else rep(1:2, c(281, 200))
  j <- sequence(tabulate(i))
  regime <- (i - 1L) %/% 3L + 1L
  truth <- c(0.2, 0.5, 0.8)[(i - 1L) %% 3L + 1L]
  n <- c(120, 300, 300)[regime]
  m <- c(600, 150, 1000)[regime]
  if (pilot) {
    delta <- c(0.035, 0.001, 0.15, rep(0.0001, 6))[i]
    failed <- j <= c(0, 2, 0, rep(3, 6))[i]
  } else {
    delta <- c(0.003, 0.002)[i]
    failed <- j <= c(2, 11)[i]
  }
  g <- ifelse(failed, NaN, truth + (-1)^j * delta)
  raw <- data.frame(
    tier = tier,
    cell_id = sprintf("n%d_m%d_r%03d", n, m, round(100 * truth)),
    seed = 2027120000 + i * 10000 + j + if (pilot) 0 else 1000,
    n = n, m = m,
    truth_sigma_g2 = truth, truth_sigma_e2 = 1 - truth, truth_ratio = truth,
    ridge = 0.01,
    estimate_sigma_g2 = g, estimate_sigma_e2 = 1 - g, estimate_ratio = g,
    converged = !failed, iterations = 8, objective = 1, gradient_norm = 0,
    runtime_seconds = 1, peak_rss_mb = 10,
    marker_hash = paste0(strrep("0", 63), "1"),
    id_hash = strrep("a", 64), kernel_hash = strrep("e", 64),
    error_class = ifelse(
      failed, ifelse(j == 1, "DomainError", "fit_not_converged"), "none"
    )
  )
  manifest <- raw[1:9]
  manifest$regime <- c("marker_rich_n120", "marker_limited", "marker_rich_n300")[regime]
  list(raw = raw, manifest = manifest)
}

w59_write <- function(data, path) {
  utils::write.table(data, path, sep = "\t", quote = FALSE, row.names = FALSE, na = "NaN")
}

test_that("pilot sizing and selective confirmation reproduce both Julia tables", {
  for (tier in c("pilot", "confirm")) {
    x <- w59_rows(tier)
    expected <- w59_expected(tier)
    out <- v07_recompute_summary(x$raw[nrow(x$raw):1, ], x$manifest, tier)
    expect_equal(nrow(out), 27L)
    expect_invisible(v07_compare_summary(out, expected))
    if (tier == "confirm") {
      expect_equal(unname(table(out$cell_status)["NOT_SCHEDULED"]), 21L)
      # All targets pass in cell two but only 189 of 200 fits converged.
      expect_true(all(out$target_pass[out$cell_status == "FAIL"]))
      expect_equal(sum(out$cell_status == "FAIL"), 3)
      expected$cell_status[7] <- "PASS"
      expect_error(v07_compare_summary(out, expected), "cell_status")
    }
  }
})

test_that("a zero-cell confirmation still reports nine cells and three targets", {
  x <- w59_rows("confirm")
  out <- v07_recompute_summary(x$raw[FALSE, ], x$manifest[FALSE, ], "confirm")
  expect_equal(nrow(out), 27)
  expect_true(all(out$cell_status == "NOT_SCHEDULED" & !out$target_pass))
  expect_true(all(out$n_attempted == 0 & out$n_expected == 0))
  expect_true(all(is.na(out$wilson_lower) & is.na(out$convergence_rate)))
  expect_true(all(is.na(out$mean_estimate) & is.finite(out$truth)))
  expect_true(all(out$failure_classes == ""))
  expect_error(v07_recompute_summary(x$raw[-1, ], x$manifest, "confirm"), "seeds")
})

test_that("TSV round trips preserve hashes, empty class lists and row identity", {
  root <- withr::local_tempdir()
  x <- w59_rows("confirm")
  row <- x$raw[1, ]
  path <- file.path(root, "raw", "confirm", row$cell_id)
  dir.create(path, recursive = TRUE)
  file <- file.path(path, paste0(row$seed, ".tsv"))
  w59_write(row, file)
  read <- v07_read_raw(root, "confirm")
  expect_identical(read$marker_hash, row$marker_hash)
  expect_true(is.na(read$estimate_ratio))
  w59_write(x$raw[2, ], file)
  expect_error(v07_read_raw(root, "confirm"), "path")
  sumfile <- file.path(root, "confirm_summary.tsv")
  w59_write(w59_expected("confirm"), sumfile)
  back <- v07_read_tsv(sumfile, v07_summary_columns)
  expect_identical(back$failure_classes[7], "")
  expect_identical(v07_failure_classes(c("none", "OverflowError", "none")),
                   "OverflowError=1;none=2")
})

test_that("even matching raw and manifest mistakes cannot change the design", {
  x <- w59_rows("pilot")
  for (field in c("truth_ratio", "truth_sigma_g2", "truth_sigma_e2", "n", "m")) {
    y <- x
    y$raw[[field]] <- y$manifest[[field]] <- x$raw[[field]] + 1
    expect_error(v07_recompute_summary(y$raw, y$manifest, "pilot"), "frozen")
  }
  x$manifest$regime[1] <- "marker_limited"
  expect_error(v07_validate_inputs(x$raw, x$manifest, "pilot"), "regime")
})

test_that("seed keys are independent of display width and reject invalid IDs", {
  x <- w59_rows("pilot")$manifest[1:2, ]
  x$seed <- c(1, 100)
  y <- x[1, ]
  y$tier <- "confirm"
  expect_error(v07_validate_disjoint_seeds(x, y), "overlap")
  for (seed in list(NA, Inf, 1.5, TRUE)) {
    y$seed <- seed
    expect_error(v07_validate_disjoint_seeds(x, y), "seed")
  }
})

test_that("constant pilot estimates retain zero SD and strict integer sizing", {
  x <- w59_rows("pilot")
  x$raw$estimate_ratio <- x$raw$truth_ratio
  out <- v07_recompute_summary(x$raw, x$manifest, "pilot")
  ratios <- out$target == "ratio"
  expect_true(all(out$pilot_sd_upper[ratios] == 0))
  expect_true(all(out$required_n_raw[ratios] == 0))
  changed <- out
  changed$required_n_raw[ratios] <- 1
  # Julia std() can round a constant non-binary decimal upward by a few
  # ulps, so ceil() reports 1. Diagnose the discrepancy without waiving it.
  changed$pilot_sd_upper[ratios] <- 1e-16
  expect_error(v07_compare_summary(out, changed), "required_n_raw.*n120_m600_r020")
})

test_that("campaign seeds follow pilot eligibility and the maximum target size", {
  p <- w59_rows("pilot")$manifest
  m <- w59_rows("confirm")$manifest
  pilot <- w59_expected("pilot")
  expect_invisible(v07_validate_schedule(p, "pilot"))
  expect_invisible(v07_validate_schedule(m, "confirm", pilot))
  expect_error(v07_validate_schedule(p[-1, ], "pilot"), "schedule")
  # Deleting even a whole cell from BOTH manifest and raw must be caught.
  expect_error(v07_validate_schedule(m[-1, ], "confirm", pilot), "schedule")
  expect_error(v07_validate_schedule(m[1:281, ], "confirm", pilot), "schedule")
  bad <- m
  bad$regime[1] <- "marker_limited"
  expect_error(v07_validate_schedule(bad, "confirm", pilot), "regime")
  m$seed[1] <- m$seed[1] + 500
  expect_error(v07_validate_schedule(m, "confirm", pilot), "schedule")
  pilot$cell_status <- "PRECISION_BLOCKER"
  expect_invisible(v07_validate_schedule(m[FALSE, ], "confirm", pilot))
  expect_error(v07_validate_schedule(m, "confirm", pilot), "schedule")
})

test_that("only genuine pre-construction failures may lack fingerprints", {
  x <- w59_rows("pilot")
  raw <- x$raw
  hashes <- c("marker_hash", "kernel_hash", "id_hash")
  raw[49, hashes] <- NA_character_
  raw$error_class[49] <- "input_all_monomorphic"
  out <- v07_recompute_summary(raw, x$manifest, "pilot")
  row <- out[out$cell_id == "n120_m600_r050", ]
  expect_equal(row$n_attempted, rep(48, 3))
  expect_equal(row$n_converged, rep(46, 3))
  expect_match(row$failure_classes, "input_all_monomorphic=1")
  partial <- raw
  partial$marker_hash[49] <- strrep("1", 64)
  expect_error(v07_recompute_summary(partial, x$manifest, "pilot"), "SHA-256")
  raw$error_class[49] <- "fit_not_converged"
  expect_error(v07_recompute_summary(raw, x$manifest, "pilot"), "SHA-256")
  raw$error_class[49] <- "input_all_monomorphic"
  raw$converged[49] <- TRUE
  expect_error(v07_recompute_summary(raw, x$manifest, "pilot"), "SHA-256")
})

w59_campaign <- function(root, tier) {
  x <- w59_rows(tier)
  filename <- if (tier == "pilot") "pilot_manifest.tsv" else "confirmation_manifest.tsv"
  w59_write(x$manifest, file.path(root, filename))
  w59_write(w59_expected(tier), file.path(root, paste0(tier, "_summary.tsv")))
  raw <- x$raw
  folder <- file.path(root, "raw", tier, raw$cell_id)
  for (path in unique(folder)) dir.create(path, recursive = TRUE)
  # Serialize once, then split into the driver's one-record files.
  lines <- capture.output(utils::write.table(
    raw, sep = "\t", quote = FALSE, row.names = FALSE, na = "NaN"
  ))
  for (i in seq_len(nrow(raw))) {
    writeLines(lines[c(1, i + 1)], file.path(folder[i], paste0(raw$seed[i], ".tsv")))
  }
}

test_that("the file gate derives the scheduled cells from the complete pilot", {
  root <- withr::local_tempdir()
  w59_campaign(root, "pilot")
  w59_campaign(root, "confirm")
  result <- v07_run_gate(root, "confirm", verify_lock = FALSE)
  expect_invisible(v07_compare_summary(result, w59_expected("confirm")))
  # A valid-looking summary alone is insufficient evidence of eligibility.
  path <- file.path(root, "confirmation_manifest.tsv")
  m <- w59_rows("confirm")$manifest
  w59_write(m[1:281, ], path)
  expect_error(v07_run_gate(root, "confirm", verify_lock = FALSE), "schedule")
  w59_write(m, path)
  expect_error(
    v07_run_gate(root, "confirm", write_lock = TRUE), "pilot_raw_sha256"
  )
  expect_false(file.exists(v07_raw_lock_path(root, "confirm")))
  p <- file.path(root, "raw", "pilot", "n120_m600_r020", "2027130001.tsv")
  row <- w59_rows("pilot")$raw[1, ]
  row$estimate_ratio <- row$estimate_ratio + 0.1
  w59_write(row, p)
  expect_error(v07_run_gate(root, "confirm", verify_lock = FALSE), "ratio|mismatch")
  args <- c(paste0("--out-dir=", root), "--tier=pilot", "--write-lock=true")
  expect_error(v07_main(args), "ratio|mismatch")
  expect_false(file.exists(v07_raw_lock_path(root, "pilot")))
})

test_that("checksum files remain relative under spaces and punctuation", {
  skip_if(!v07_has_sha256_command())
  root <- file.path(withr::local_tempdir(), "G5 + [R]")
  cell <- "n120_m600_r020"
  dir.create(file.path(root, "raw", "pilot", cell), recursive = TRUE)
  rel <- file.path("raw", "pilot", cell, "2027130001.tsv")
  w59_write(w59_rows("pilot")$raw[1, ], file.path(root, rel))
  lock <- v07_write_raw_lock(root, "pilot")
  expect_identical(lock$path, rel)
  expect_invisible(v07_verify_raw_lock(root, "pilot"))
})

test_that("integer counts are exact even inside the real-valued tolerance", {
  out <- w59_expected("confirm")
  for (field in c("n_expected", "n_attempted", "n_converged", "n_bias_rows",
                  "required_n_raw", "required_n")) {
    bad <- out
    bad[[field]][1] <- bad[[field]][1] + 1e-11
    expect_error(v07_compare_summary(out, bad), field)
  }
})

test_that("campaign results cannot hide a wrong flag or variance ratio", {
  raw <- w59_rows("confirm")$raw
  expect_invisible(v07_check_estimates(raw))
  failed <- raw
  failed$converged[1] <- TRUE
  expect_error(v07_check_estimates(failed), "converged")
  failed$error_class[1] <- "none"
  expect_error(v07_check_estimates(failed), "finite")
  raw$error_class[3] <- "fit_not_converged"
  expect_error(v07_check_estimates(raw), "converged")
  raw$error_class[3] <- "none"
  raw$estimate_ratio[3] <- 0.3
  expect_error(v07_check_estimates(raw), "ratio")
  # A finite but non-converged fit stays in the denominator only.
  raw$converged[3] <- FALSE
  raw$error_class[3] <- "fit_not_converged"
  expect_invisible(v07_check_estimates(raw))
})

test_that("batch checksums preserve file order and the existing lock format", {
  skip_if(!v07_has_sha256_command())
  root <- withr::local_tempdir()
  files <- file.path(root, c("b.txt", "a.txt"))
  writeBin(charToRaw("abc"), files[1])
  writeBin(raw(), files[2])
  expect_identical(v07_hash_files(files), c(
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
    "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
  ))
})
