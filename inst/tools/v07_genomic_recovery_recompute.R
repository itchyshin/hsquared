#!/usr/bin/env Rscript

# Independent R recomputation gate for the v0.7 genomic public-activation
# recovery campaign. This file deliberately uses base R only and does not call
# hsquared or the Julia summary implementation.

v07_result_columns <- c(
  "tier",
  "cell_id",
  "seed",
  "n",
  "m",
  "truth_sigma_g2",
  "truth_sigma_e2",
  "truth_ratio",
  "ridge",
  "estimate_sigma_g2",
  "estimate_sigma_e2",
  "estimate_ratio",
  "converged",
  "iterations",
  "objective",
  "gradient_norm",
  "runtime_seconds",
  "peak_rss_mb",
  "marker_hash",
  "id_hash",
  "kernel_hash",
  "error_class"
)

v07_manifest_columns <- c(
  "tier",
  "cell_id",
  "seed",
  "n",
  "m",
  "truth_sigma_g2",
  "truth_sigma_e2",
  "truth_ratio",
  "ridge",
  "regime"
)

v07_summary_columns <- c(
  "tier",
  "cell_id",
  "n_expected",
  "n_attempted",
  "n_converged",
  "n_bias_rows",
  "convergence_rate",
  "wilson_lower",
  "wilson_upper",
  "target",
  "truth",
  "mean_estimate",
  "bias",
  "mcse",
  "pilot_sd_upper",
  "bias_ci_lower",
  "bias_ci_upper",
  "margin",
  "target_pass",
  "required_n_raw",
  "required_n",
  "cell_status",
  "failure_classes"
)

# Design 44 G5. Julia assigns seed blocks in regime-major order, with
# ratio varying fastest. Even cells omitted from confirmation have a truth.
v07_cells <- data.frame(
  n = rep(c(120, 300, 300), each = 3),
  m = rep(c(600, 150, 1000), each = 3),
  regime = rep(
    c("marker_rich_n120", "marker_limited", "marker_rich_n300"),
    each = 3
  ),
  truth_ratio = rep(c(0.2, 0.5, 0.8), 3),
  stringsAsFactors = FALSE
)
v07_cells$truth_sigma_g2 <- v07_cells$truth_ratio
v07_cells$truth_sigma_e2 <- 1 - v07_cells$truth_ratio
v07_expected_cells <- with(
  v07_cells, sprintf("n%d_m%d_r%03d", n, m, round(100 * truth_ratio))
)
rownames(v07_cells) <- v07_expected_cells

v07_abort <- function(...) stop(sprintf(...), call. = FALSE)

v07_read_tsv <- function(path, columns) {
  if (!file.exists(path)) {
    v07_abort("missing file: %s", path)
  }
  # A one-row file can contain a digest made entirely of digits. Type
  # inference would silently strip its leading zeros before rbind().
  out <- utils::read.delim(
    path,
    header = TRUE,
    sep = "\t",
    quote = "",
    comment.char = "",
    colClasses = "character",
    fill = FALSE,
    row.names = NULL,
    stringsAsFactors = FALSE,
    check.names = FALSE,
    na.strings = c("NA", "NaN")
  )
  if (!identical(names(out), columns)) {
    v07_abort("schema drift in %s", path)
  }
  out
}

v07_read_raw <- function(out_dir, tier, allow_empty = FALSE) {
  root <- file.path(out_dir, "raw", tier)
  if (!dir.exists(root) && !allow_empty) {
    v07_abort("missing raw result directory: %s", root)
  }
  paths <- v07_tier_raw_files(out_dir, tier)
  if (!length(paths)) {
    if (allow_empty) {
      out <- as.data.frame(matrix(character(), 0L, length(v07_result_columns)))
      names(out) <- v07_result_columns
      return(out)
    }
    v07_abort("no raw result files under %s", root)
  }
  rows <- lapply(paths, v07_read_tsv, columns = v07_result_columns)
  if (any(vapply(rows, nrow, integer(1)) != 1L)) {
    v07_abort("each raw result file must contain exactly one row")
  }
  out <- v07_normalize_raw(do.call(rbind, rows))
  expected <- file.path(root, out$cell_id, paste0(as.integer(out$seed), ".tsv"))
  if (any(paths != expected)) {
    v07_abort(
      "raw result path disagrees with cell or seed: %s",
      paths[which(paths != expected)[1L]]
    )
  }
  attr(out, "raw_paths") <- normalizePath(
    paths,
    winslash = "/",
    mustWork = TRUE
  )
  rownames(out) <- NULL
  out
}

v07_as_numeric <- function(x, field) {
  if (is.logical(x) && any(!is.na(x))) {
    v07_abort("field %s contains logical values", field)
  }
  if (is.factor(x)) x <- as.character(x)
  out <- suppressWarnings(as.numeric(x))
  bad <- is.na(out) & !is.na(x)
  if (any(bad)) {
    v07_abort("field %s contains nonnumeric values", field)
  }
  if (field %in% c("seed", "n", "m")) {
    if (any(!is.finite(out) | out != trunc(out) | out < 1 | out > .Machine$integer.max)) {
      v07_abort("%s must contain positive integers in the campaign range", field)
    }
  }
  out
}

v07_normalize_raw <- function(raw) {
  for (field in c(
    "seed",
    "n",
    "m",
    "truth_sigma_g2",
    "truth_sigma_e2",
    "truth_ratio",
    "ridge",
    "estimate_sigma_g2",
    "estimate_sigma_e2",
    "estimate_ratio",
    "iterations",
    "objective",
    "gradient_norm",
    "runtime_seconds",
    "peak_rss_mb"
  )) {
    raw[[field]] <- v07_as_numeric(raw[[field]], field)
  }
  conv <- tolower(as.character(raw$converged))
  if (any(!conv %in% c("true", "false"))) {
    v07_abort("converged must be true or false")
  }
  raw$converged <- conv == "true"
  raw
}

# Check the Julia driver's emitted values before averaging them. A failed fit
# can carry estimates, but a successful one must have three finite targets.
v07_check_estimates <- function(raw) {
  ok <- raw$converged
  if (anyNA(raw$error_class) || any(ok != (raw$error_class == "none"))) {
    v07_abort("converged flag disagrees with error_class")
  }
  g <- raw$estimate_sigma_g2[ok]
  e <- raw$estimate_sigma_e2[ok]
  ratio <- raw$estimate_ratio[ok]
  if (any(!is.finite(g) | !is.finite(e) | !is.finite(ratio))) {
    v07_abort("converged estimates must be finite")
  }
  total <- g + e
  if (
    any(g < 0 | e < 0 | total <= 0 | !is.finite(total)) ||
      any(abs(ratio - g / total) > 1e-10)
  ) {
    v07_abort("estimate_ratio disagrees with the genomic and residual variances")
  }
  invisible(TRUE)
}

v07_normalize_manifest <- function(manifest) {
  for (field in c(
    "seed",
    "n",
    "m",
    "truth_sigma_g2",
    "truth_sigma_e2",
    "truth_ratio",
    "ridge"
  )) {
    manifest[[field]] <- v07_as_numeric(manifest[[field]], field)
  }
  manifest
}

v07_keys <- function(x) {
  if (!nrow(x)) return(character())
  paste(x$tier, x$cell_id, as.integer(x$seed), sep = "\r")
}

v07_assert_unique_keys <- function(x, label) {
  keys <- v07_keys(x)
  if (anyDuplicated(keys)) {
    v07_abort("duplicate tier/cell/seed key in %s", label)
  }
  invisible(TRUE)
}

v07_assert_sha256 <- function(x, field) {
  if (any(!grepl("^[[:xdigit:]]{64}$", x))) {
    v07_abort(
      "%s must contain lowercase or uppercase SHA-256 hex digests",
      field
    )
  }
}

v07_validate_design <- function(manifest, tolerance = 1e-10) {
  if (any(!is.finite(manifest$ridge) | abs(manifest$ridge - 0.01) > tolerance)) {
    v07_abort("manifest ridge differs from frozen ridge 0.01")
  }
  design <- v07_cells[as.character(manifest$cell_id), , drop = FALSE]
  if (anyNA(manifest$regime) || any(manifest$regime != design$regime)) {
    v07_abort("manifest regime differs from frozen design")
  }
  for (field in setdiff(names(design), "regime")) {
    delta <- abs(manifest[[field]] - design[[field]])
    if (any(!is.finite(delta) | delta > tolerance)) {
      v07_abort("manifest %s differs from frozen design", field)
    }
  }
  invisible(TRUE)
}

v07_validate_inputs <- function(
  raw,
  manifest,
  tier,
  expected_cells = v07_expected_cells,
  tolerance = 1e-10
) {
  raw <- v07_normalize_raw(raw)
  manifest <- v07_normalize_manifest(manifest)
  v07_assert_unique_keys(raw, "raw results")
  v07_assert_unique_keys(manifest, "manifest")

  if (
    !tier %in% c("pilot", "confirm") ||
      any(!raw$tier %in% tier) || any(!manifest$tier %in% tier)
  ) {
    v07_abort("tier mismatch: expected %s", tier)
  }
  if (
    any(!expected_cells %in% v07_expected_cells) ||
      any(!manifest$cell_id %in% expected_cells) ||
      (tier == "pilot" && !setequal(manifest$cell_id, expected_cells))
  ) {
    v07_abort("manifest cell labels differ from the frozen cell set")
  }
  if (!identical(sort(v07_keys(raw)), sort(v07_keys(manifest)))) {
    v07_abort("raw attempted seeds do not exactly equal manifest seeds")
  }
  v07_validate_design(manifest, tolerance)

  joined <- match(v07_keys(raw), v07_keys(manifest))
  for (field in c(
    "n",
    "m",
    "truth_sigma_g2",
    "truth_sigma_e2",
    "truth_ratio",
    "ridge"
  )) {
    delta <- abs(raw[[field]] - manifest[[field]][joined])
    if (any(!is.finite(delta)) || any(delta > tolerance)) {
      v07_abort("raw/manifest mismatch in %s", field)
    }
  }

  if (anyNA(raw$error_class) || any(!nzchar(trimws(raw$error_class)))) {
    v07_abort("every attempt must have an error_class")
  }
  # Julia cannot fingerprint a panel with no retained markers. Its failed
  # attempt still belongs in the denominator. Never accept partial hashes.
  hashes <- c("marker_hash", "id_hash", "kernel_hash")
  no_panel <- !raw$converged & raw$error_class == "input_all_monomorphic" &
    is.na(raw$estimate_sigma_g2) & is.na(raw$estimate_sigma_e2) &
    is.na(raw$estimate_ratio) &
    rowSums(is.na(raw[hashes])) == length(hashes)
  for (field in hashes) {
    v07_assert_sha256(as.character(raw[[field]][!no_panel]), field)
  }
  # IDs are deterministically id1,...,idn. Therefore every seed with the same n
  # must have exactly the same order fingerprint, even though marker/kernel
  # fingerprints legitimately vary by seed.
  id_hashes_by_n <- split(raw$id_hash[!no_panel], raw$n[!no_panel])
  if (
    any(vapply(id_hashes_by_n, function(x) length(unique(x)) != 1L, logical(1)))
  ) {
    v07_abort("ID-order fingerprints disagree within an n regime")
  }
  raw
}

v07_validate_disjoint_seeds <- function(pilot_manifest, confirm_manifest) {
  pilot_manifest <- v07_normalize_manifest(pilot_manifest)
  confirm_manifest <- v07_normalize_manifest(confirm_manifest)
  overlap <- intersect(pilot_manifest$seed, confirm_manifest$seed)
  if (length(overlap)) {
    v07_abort("pilot and confirmation seed blocks overlap")
  }
  invisible(TRUE)
}

# Enforce the full schedule at the campaign boundary. Small, independent
# arithmetic checks can still use v07_recompute_summary() on a single cell.
v07_validate_schedule <- function(manifest, tier, pilot = NULL) {
  manifest <- v07_normalize_manifest(manifest)
  if (any(!manifest$cell_id %in% v07_expected_cells) ||
      any(!manifest$tier %in% tier)) {
    v07_abort("unexpected cell or tier in %s seed schedule", tier)
  }
  v07_validate_design(manifest)
  base <- 2027120000 + 10000 * seq_along(v07_expected_cells)
  sizes <- rep(48L, length(base))
  if (tier == "confirm") {
    if (is.null(pilot)) v07_abort("confirmation needs a checked pilot summary")
    # required_n is the cell maximum across all three targets. The capped
    # value of 2000 on a PRECISION_BLOCKER row is never a request to run it.
    plan <- pilot[pilot$target == "ratio", , drop = FALSE]
    plan <- plan[match(v07_expected_cells, plan$cell_id), , drop = FALSE]
    sizes <- ifelse(
      plan$cell_status == "CONFIRMATION_ELIGIBLE", plan$required_n, 0
    )
    base <- base + 1000
  }
  for (i in seq_along(base)) {
    cell <- v07_expected_cells[i]
    actual <- manifest$seed[manifest$cell_id == cell]
    expected <- base[i] + seq_len(sizes[i])
    if (length(actual) != length(expected) || !setequal(actual, expected)) {
      v07_abort("%s seed schedule differs for %s", tier, cell)
    }
  }
  invisible(TRUE)
}

v07_wilson <- function(k, n, z = stats::qnorm(0.975)) {
  if (!n) {
    return(c(lower = NA_real_, upper = NA_real_))
  }
  phat <- k / n
  den <- 1 + z^2 / n
  center <- (phat + z^2 / (2 * n)) / den
  half <- z * sqrt(phat * (1 - phat) / n + z^2 / (4 * n^2)) / den
  c(lower = center - half, upper = center + half)
}

v07_failure_classes <- function(x) {
  if (!length(x)) return("")
  # Match Julia's string ordering independently of LC_COLLATE.
  classes <- sort(unique(as.character(x)), method = "radix")
  counts <- tabulate(match(x, classes), nbins = length(classes))
  paste(paste0(classes, "=", counts), collapse = ";")
}

v07_recompute_summary <- function(
  raw,
  manifest,
  tier,
  expected_cells = v07_expected_cells
) {
  raw <- v07_validate_inputs(raw, manifest, tier, expected_cells)
  manifest <- v07_normalize_manifest(manifest)
  z <- stats::qnorm(0.975)
  output <- list()

  for (cell in expected_cells) {
    cr <- raw[raw$cell_id == cell, , drop = FALSE]
    cm <- manifest[manifest$cell_id == cell, , drop = FALSE]
    finite <- is.finite(cr$estimate_sigma_g2) &
      is.finite(cr$estimate_sigma_e2) &
      is.finite(cr$estimate_ratio)
    eligible <- cr$converged & finite
    n_attempted <- nrow(cr)
    n_converged <- sum(eligible)
    rate <- if (n_attempted) n_converged / n_attempted else NA_real_
    wilson <- v07_wilson(n_converged, n_attempted, z)
    truths <- v07_cells[cell, , drop = FALSE]
    truth_fields <- c("truth_sigma_g2", "truth_sigma_e2", "truth_ratio")
    if (nrow(unique(cm[truth_fields])) > 1L) {
      v07_abort("truth varies within cell %s", cell)
    }
    targets <- list(
      c("sigma_g2", "estimate_sigma_g2", "truth_sigma_g2"),
      c("sigma_e2", "estimate_sigma_e2", "truth_sigma_e2"),
      c("ratio", "estimate_ratio", "truth_ratio")
    )
    stats_rows <- lapply(targets, function(spec) {
      truth <- truths[[spec[[3L]]]]
      margin <- if (spec[[1L]] == "ratio") 0.02 else 0.05 * truth
      values <- cr[[spec[[2L]]]][eligible]
      mean_estimate <- if (length(values)) mean(values) else NA_real_
      bias <- mean_estimate - truth
      sd_estimate <- if (length(values) > 1L) stats::sd(values) else NA_real_
      mcse <- sd_estimate / sqrt(length(values))
      if (tier == "pilot" && is.finite(sd_estimate)) {
        # Frozen preregistration: protect confirmation sizing against downward
        # noise in the 48-seed pilot SD. This is the one-sided 95% upper
        # confidence bound for a Normal standard deviation.
        df <- length(values) - 1L
        sd_upper <- sd_estimate * sqrt(df / stats::qchisq(0.05, df = df))
        required_raw <- ceiling((z * sd_upper / (margin / 2))^2)
        ci <- c(NA_real_, NA_real_)
        target_pass <- FALSE
      } else if (tier == "confirm" && is.finite(mcse)) {
        sd_upper <- NA_real_
        critical <- stats::qt(0.975, df = length(values) - 1L)
        ci <- bias + c(-1, 1) * critical * mcse
        target_pass <- ci[[1L]] > -margin && ci[[2L]] < margin
        required_raw <- 0
      } else {
        sd_upper <- NA_real_
        required_raw <- 0
        ci <- c(NA_real_, NA_real_)
        target_pass <- FALSE
      }
      data.frame(
        target = spec[[1L]],
        truth = truth,
        mean_estimate = mean_estimate,
        bias = bias,
        mcse = mcse,
        bias_ci_lower = ci[[1L]],
        pilot_sd_upper = sd_upper,
        bias_ci_upper = ci[[2L]],
        margin = margin,
        target_pass = target_pass,
        required_n_raw = required_raw,
        stringsAsFactors = FALSE
      )
    })
    stats_rows <- do.call(rbind, stats_rows)
    raw_max <- max(stats_rows$required_n_raw)
    required_n <- min(max(200, raw_max), 2000)
    cell_status <- if (tier == "confirm" && !nrow(cm)) {
      "NOT_SCHEDULED"
    } else if (tier == "pilot" && rate < 0.95) {
      "STOP_LOW_PILOT_CONVERGENCE"
    } else if (tier == "pilot" && max(200, raw_max) > 2000) {
      "PRECISION_BLOCKER"
    } else if (tier == "pilot") {
      "CONFIRMATION_ELIGIBLE"
    } else if (
      all(stats_rows$target_pass) && rate >= 0.95 && wilson[[1L]] >= 0.90
    ) {
      "PASS"
    } else {
      "FAIL"
    }
    common <- data.frame(
      tier = tier,
      cell_id = cell,
      n_expected = nrow(cm),
      n_attempted = n_attempted,
      n_converged = n_converged,
      n_bias_rows = n_converged,
      convergence_rate = rate,
      wilson_lower = wilson[[1L]],
      wilson_upper = wilson[[2L]],
      stringsAsFactors = FALSE
    )
    tail <- data.frame(
      required_n = required_n,
      cell_status = cell_status,
      failure_classes = v07_failure_classes(cr$error_class),
      stringsAsFactors = FALSE
    )
    output[[cell]] <- cbind(
      common[rep(1L, 3L), ],
      stats_rows,
      tail[rep(1L, 3L), ]
    )
  }
  out <- do.call(rbind, output)
  rownames(out) <- NULL
  out[v07_summary_columns]
}

v07_numeric_matches <- function(x, y, tolerance) {
  same_missing <- is.na(x) == is.na(y)
  same_value <- is.na(x) |
    (is.finite(x) & is.finite(y) & abs(x - y) <= tolerance)
  same_missing & same_value
}

v07_compare_summary <- function(recomputed, julia_summary, tolerance = 1e-10) {
  if (!identical(names(julia_summary), v07_summary_columns)) {
    v07_abort("Julia summary schema drift")
  }
  key <- function(x) paste(x$tier, x$cell_id, x$target, sep = "\r")
  if (anyDuplicated(key(recomputed)) || anyDuplicated(key(julia_summary))) {
    v07_abort("duplicate tier/cell/target row in summary")
  }
  if (!identical(sort(key(recomputed)), sort(key(julia_summary)))) {
    v07_abort("R and Julia summary keys differ")
  }
  julia_summary <- julia_summary[
    match(key(recomputed), key(julia_summary)),
    ,
    drop = FALSE
  ]
  count_fields <- c(
    "n_expected",
    "n_attempted",
    "n_converged",
    "n_bias_rows",
    "required_n_raw",
    "required_n"
  )
  numeric_fields <- c(
    "convergence_rate",
    "wilson_lower",
    "wilson_upper",
    "truth",
    "mean_estimate",
    "bias",
    "mcse",
    "bias_ci_lower",
    "bias_ci_upper",
    "pilot_sd_upper",
    "margin"
  )
  logical_fields <- "target_pass"
  character_fields <- c(
    "tier",
    "cell_id",
    "target",
    "cell_status",
    "failure_classes"
  )
  for (field in c(count_fields, numeric_fields)) {
    lhs <- v07_as_numeric(recomputed[[field]], field)
    rhs <- v07_as_numeric(julia_summary[[field]], field)
    tol <- if (field %in% count_fields) 0 else tolerance
    bad <- which(!v07_numeric_matches(lhs, rhs, tol))
    if (length(bad)) {
      i <- bad[1L]
      v07_abort(
        "summary mismatch in %s for %s/%s/%s (R %.17g, Julia %.17g)",
        field, recomputed$tier[i], recomputed$cell_id[i], recomputed$target[i],
        lhs[i], rhs[i]
      )
    }
  }
  for (field in logical_fields) {
    lhs <- tolower(as.character(recomputed[[field]]))
    rhs <- tolower(as.character(julia_summary[[field]]))
    if (!identical(lhs, rhs)) v07_abort("summary mismatch in %s", field)
  }
  for (field in character_fields) {
    if (
      !identical(
        as.character(recomputed[[field]]),
        as.character(julia_summary[[field]])
      )
    ) {
      v07_abort("summary mismatch in %s", field)
    }
  }
  invisible(TRUE)
}

# Older R versions need a platform command for SHA-256.
v07_extract_sha256 <- function(output) {
  output <- tolower(trimws(output))
  unix_candidates <- sub("^([0-9a-f]{64})[[:space:]].*$", "\\1", output)
  unix_candidates <- unix_candidates[grepl("^[0-9a-f]{64}$", unix_candidates)]
  certutil_candidates <- gsub("[[:space:]]", "", output)
  certutil_candidates <- certutil_candidates[
    grepl("^[0-9a-f]{64}$", certutil_candidates)
  ]
  candidates <- unique(c(unix_candidates, certutil_candidates))

  if (length(candidates) != 1L) {
    v07_abort("SHA-256 command did not return exactly one digest")
  }

  candidates[[1L]]
}

v07_sha256 <- function(path) {
  path <- shQuote(normalizePath(path, mustWork = TRUE))
  commands <- list(
    list(command = "shasum", args = c("-a", "256", path)),
    list(command = "sha256sum", args = path),
    list(command = "certutil", args = c("-hashfile", path, "SHA256"))
  )

  for (candidate in commands) {
    if (!nzchar(Sys.which(candidate$command))) {
      next
    }
    output <- tryCatch(
      suppressWarnings(system2(
        candidate$command,
        candidate$args,
        stdout = TRUE,
        stderr = TRUE
      )),
      error = function(...) NULL
    )
    if (
      is.null(output) ||
        (!is.null(attr(output, "status")) && attr(output, "status") != 0L)
    ) {
      next
    }
    digest <- tryCatch(v07_extract_sha256(output), error = function(...) NULL)
    if (!is.null(digest)) return(digest)
  }

  v07_abort(
    "no usable SHA-256 command is available (tried shasum, sha256sum, certutil)"
  )
}

v07_hash_files <- function(files) {
  # Hash the complete tier in one call when the R installation supports it.
  # Keep the original command backend and the same ordered, two-column lock.
  if ("sha256sum" %in% getNamespaceExports("tools")) {
    hashes <- unname(tools::sha256sum(files))
    v07_assert_sha256(hashes, "file checksums")
    return(hashes)
  }
  unname(vapply(files, v07_sha256, character(1)))
}

v07_has_sha256_command <- function() {
  probe <- tempfile("hsquared-v07-sha256-")
  on.exit(unlink(probe), add = TRUE)
  writeLines("SHA-256 backend probe", probe, useBytes = TRUE)
  !inherits(try(v07_hash_files(probe), silent = TRUE), "try-error")
}

v07_raw_lock_path <- function(out_dir, tier) {
  if (!tier %in% c("pilot", "confirm")) {
    v07_abort("tier must be pilot or confirm")
  }
  file.path(out_dir, paste0(tier, "_raw_sha256.tsv"))
}

v07_tier_raw_files <- function(out_dir, tier) {
  root <- file.path(out_dir, "raw", tier)
  sort(list.files(
    root,
    pattern = "\\.tsv$",
    recursive = TRUE,
    full.names = TRUE
  ))
}

v07_relative_paths <- function(out_dir, files) {
  root <- paste0(normalizePath(out_dir, winslash = "/", mustWork = TRUE), "/")
  paths <- normalizePath(files, winslash = "/", mustWork = TRUE)
  if (!all(startsWith(paths, root))) v07_abort("raw file outside campaign directory")
  substring(paths, nchar(root) + 1L)
}

v07_write_raw_lock <- function(
  out_dir,
  tier,
  path = v07_raw_lock_path(out_dir, tier)
) {
  if (file.exists(path)) {
    v07_abort("raw campaign checksum lock already exists; refusing to reseal")
  }
  files <- v07_tier_raw_files(out_dir, tier)
  if (!length(files)) {
    v07_abort("no raw %s TSV files to seal", tier)
  }
  lock <- data.frame(
    path = v07_relative_paths(out_dir, files),
    sha256 = v07_hash_files(files),
    stringsAsFactors = FALSE
  )
  utils::write.table(lock, path, sep = "\t", row.names = FALSE, quote = FALSE)
  invisible(lock)
}

v07_verify_raw_lock <- function(
  out_dir,
  tier,
  path = v07_raw_lock_path(out_dir, tier)
) {
  lock <- v07_read_tsv(path, c("path", "sha256"))
  current_paths <- v07_relative_paths(out_dir, v07_tier_raw_files(out_dir, tier))
  if (!identical(sort(as.character(lock$path)), sort(current_paths))) {
    v07_abort("%s raw checksum lock file set differs from current files", tier)
  }
  current <- v07_hash_files(file.path(out_dir, lock$path))
  if (!identical(current, as.character(lock$sha256))) {
    v07_abort("raw campaign checksum lock does not match current files")
  }
  invisible(TRUE)
}

v07_run_gate <- function(
  out_dir, tier, tolerance = 1e-10, verify_lock = TRUE, write_lock = FALSE
) {
  if (!tier %in% c("pilot", "confirm")) {
    v07_abort("tier must be pilot or confirm")
  }
  check_tier <- function(name, manifest) {
    empty <- name == "confirm" && !nrow(manifest)
    raw <- v07_read_raw(out_dir, name, allow_empty = empty)
    sealing <- write_lock && name == tier
    if (
      verify_lock && !sealing &&
        (!empty || file.exists(v07_raw_lock_path(out_dir, name)))
    ) {
      v07_verify_raw_lock(out_dir, name)
    }
    if (nrow(raw)) v07_check_estimates(raw)
    recomputed <- v07_recompute_summary(raw, manifest, name)
    julia <- v07_read_tsv(
      file.path(out_dir, paste0(name, "_summary.tsv")),
      v07_summary_columns
    )
    v07_compare_summary(recomputed, julia, tolerance)
    recomputed
  }

  # Neither the confirmation manifest nor the Julia summary can establish
  # which cells were eligible. Derive that decision from all 432 pilot rows.
  pilot_manifest <- v07_read_tsv(
    file.path(out_dir, "pilot_manifest.tsv"), v07_manifest_columns
  )
  v07_validate_schedule(pilot_manifest, "pilot")
  pilot <- check_tier("pilot", pilot_manifest)
  path <- file.path(out_dir, "confirmation_manifest.tsv")
  if (tier == "confirm" || file.exists(path)) {
    confirm <- v07_read_tsv(path, v07_manifest_columns)
    v07_validate_disjoint_seeds(pilot_manifest, confirm)
    v07_validate_schedule(confirm, "confirm", pilot)
  }
  result <- if (tier == "pilot") pilot else check_tier("confirm", confirm)
  # Never seal an invalid or incomplete run. When sealing confirmation the
  # pilot lock must already have been checked above.
  if (write_lock && any(result$n_attempted > 0)) {
    v07_write_raw_lock(out_dir, tier)
    v07_verify_raw_lock(out_dir, tier)
  }
  invisible(result)
}

v07_option <- function(args, key, default = NULL) {
  prefix <- paste0("--", key, "=")
  hit <- args[startsWith(args, prefix)]
  if (!length(hit)) {
    return(default)
  }
  sub(prefix, "", hit[[1L]], fixed = TRUE)
}

v07_main <- function(args = commandArgs(trailingOnly = TRUE)) {
  out_dir <- v07_option(args, "out-dir")
  tier <- v07_option(args, "tier")
  if (is.null(out_dir) || is.null(tier) || !tier %in% c("pilot", "confirm")) {
    v07_abort(
      "usage: Rscript tools/v07_genomic_recovery_recompute.R --out-dir=PATH --tier=pilot|confirm [--write-lock=true]"
    )
  }
  write_lock <- identical(
    tolower(v07_option(args, "write-lock", "false")),
    "true"
  )
  result <- v07_run_gate(out_dir, tier, write_lock = write_lock)
  message(sprintf(
    "v0.7 %s R and Julia summaries agree (%d rows)",
    tier,
    nrow(result)
  ))
  cells <- result[result$target == "ratio", ]
  message(v07_failure_classes(cells$cell_status))
}

if (sys.nframe() == 0L) {
  v07_main()
}
