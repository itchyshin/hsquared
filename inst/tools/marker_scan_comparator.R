# Independent comparator for the intercept-only genome_wide_scan_parity panel.
# One phenotype per unrelated animal. Dosage counts copies of ALT (C).
# This file is sourced by the standalone runner and the offline regression tests.

scan_panel <- function(ph, mk) {
  if (!setequal(names(ph), c("id", "y")) || anyDuplicated(names(ph)) ||
      !"id" %in% names(mk)) {
    stop("Expected unique id and y columns in phenotypes and an id column in markers.")
  }
  valid_ids <- function(x) {
    is.character(x) && length(x) > 0L && !anyNA(x) &&
      !anyDuplicated(x) && all(grepl("^[A-Za-z0-9_.-]+$", x)) && !any(x == ".")
  }
  if (!valid_ids(ph$id) || !valid_ids(mk$id) || !setequal(ph$id, mk$id)) {
    stop("Each id must occur once in both the phenotype and marker files.")
  }
  if (!is.numeric(ph$y) || any(!is.finite(ph$y)) || length(ph$y) < 3L ||
      length(unique(ph$y)) < 2L) {
    stop("Expected at least three finite, nonconstant phenotype values.")
  }
  if (anyDuplicated(names(mk)) || !valid_ids(setdiff(names(mk), "id"))) {
    stop("Expected unique marker names suitable for VCF.")
  }
  M <- as.matrix(mk[match(ph$id, mk$id), names(mk) != "id", drop = FALSE])
  rownames(M) <- ph$id
  if (!is.numeric(M) || !all(M %in% 0:2)) {
    stop("PLINK hard calls require complete integer dosages of 0, 1 or 2.")
  }
  if (any(apply(M, 2L, function(x) all(x == x[1L])))) {
    stop("Cannot test a constant marker.")
  }
  list(y = ph$y, M = M)
}

read_scan_panel <- function(path) {
  read <- function(file) {
    utils::read.csv(file.path(path, file), colClasses = c(id = "character"),
                    check.names = FALSE, na.strings = "", stringsAsFactors = FALSE)
  }
  scan_panel(read("phenotypes.csv"), read("markers.csv"))
}

# HSquared.jl 19ffdc3, src/genomic.jl, _standard_normal_two_sided_pvalue.
# The central approximation is part of the serialized Julia contract.
scan_wald_p <- function(z) {
  x <- abs(z)
  t <- 1 / (1 + 0.2316419 * x)
  poly <- 0.319381530 * t - 0.356563782 * t^2 + 1.781477937 * t^3 -
    1.821255978 * t^4 + 1.330274429 * t^5
  p <- 2 * stats::dnorm(x) * poly
  p[x == 0] <- 1
  p[x >= 8] <- 2 * stats::pnorm(-x[x >= 8])
  p
}

# Fit y ~ 1 + dosage by QR. Columns after the first are permutations of y.
# With only an intercept, permuting the null residuals and restoring the
# fitted mean is equivalent to permuting y. No animal variance enters here.
scan_reference <- function(panel, orders = NULL) {
  M <- panel$M
  n <- nrow(M)
  Y <- cbind(y = panel$y)
  if (!is.null(orders)) {
    if (!is.matrix(orders) || !is.numeric(orders) || nrow(orders) != n ||
        !ncol(orders) || anyNA(orders) ||
        !all(apply(orders, 2L, function(i) all(sort(i) == seq_len(n))))) {
      stop("Each permutation must contain all sample indices exactly once.")
    }
    Y <- cbind(Y, matrix(panel$y[orders], nrow = n))
    colnames(Y) <- c("y", paste0("perm", seq_len(ncol(orders))))
  }
  effect <- se <- matrix(NA_real_, ncol(M), ncol(Y),
                         dimnames = list(colnames(M), colnames(Y)))
  unit_se <- numeric(ncol(M))
  total <- sum((panel$y - mean(panel$y))^2)
  for (j in seq_len(ncol(M))) {
    fit <- stats::lm.fit(cbind(1, M[, j]), Y)
    rss <- colSums(as.matrix(fit$residuals)^2)
    if (any(rss <= .Machine$double.eps * total)) {
      stop("Cannot estimate residual variance for marker ", colnames(M)[j], ".")
    }
    effect[j, ] <- as.matrix(fit$coefficients)[2L, ]
    unit_se[j] <- sqrt(chol2inv(qr.R(fit$qr))[2L, 2L])
    se[j, ] <- unit_se[j] * sqrt(rss / fit$df.residual)
  }

  # Julia's fixed-variance scan uses sigma_e2 = 1 in the fixture, hence
  # chisq = regression sum of squares. gwas() estimates a variance per marker.
  ss <- (effect / unit_se)^2
  t_stat <- effect / se
  chisq <- t_stat[, 1L]^2
  p <- scan_wald_p(t_stat[, 1L])
  table <- data.frame(
    marker = colnames(M), effect = effect[, 1L], se = se[, 1L],
    z = t_stat[, 1L], chisq = chisq, p_value = p,
    bonferroni_p = stats::p.adjust(p, "bonferroni"),
    bh_qvalue = stats::p.adjust(p, "BH"), lod = chisq / (2 * log(10)),
    row.names = NULL
  )
  calibration <- if (!is.null(orders)) scan_calibration(ss, total, n - 2L)
  list(Y = Y, effect = effect, se = se, unit_se = unit_se, ss = ss,
       t_stat = t_stat, table = table, calibration = calibration)
}

# The add-one probabilities use >=, including ties. The display threshold
# interpolates the maxima of regression sums of squares S, then converts S
# to t^2 = df * S / (total - S). Quantiles and that transform do not commute.
scan_calibration <- function(ss, total, df, alpha = 0.05) {
  if (!is.matrix(ss) || ncol(ss) < 2L || !nrow(ss) || any(!is.finite(ss)) ||
      any(ss < 0 | ss >= total)) {
    stop("Expected finite sums of squares for the observation and each permutation.")
  }
  if (length(alpha) != 1L || !is.finite(alpha) || alpha <= 0 || alpha >= 1) {
    stop("Expected alpha strictly between zero and one.")
  }
  maxima <- unname(apply(ss[, -1L, drop = FALSE], 2L, max))
  p <- vapply(ss[, 1L], function(x) {
    (1 + sum(maxima >= x)) / ncol(ss)
  }, numeric(1), USE.NAMES = FALSE)
  cutoff <- stats::quantile(maxima, 1 - alpha, type = 7, names = FALSE)
  list(maxima = maxima, p = p, threshold = df * cutoff / (total - cutoff) / (2 * log(10)))
}

# This is a post-fit fixture, with supplied variances, not a REML fit. Supply
# the genotypes in reverse order to exercise the public ID join.
scan_bridge <- function(panel) {
  n <- nrow(panel$M)
  parents <- rep(NA_character_, n)
  fit <- hsquared:::hs_new_fit(
    spec = list(method = "REML", family = list(family = "gaussian", link = "identity"),
                target = "ai_reml"),
    payload = list(
      y = panel$y, X = matrix(1, n, 1L),
      Z = Matrix::sparseMatrix(i = seq_len(n), j = seq_len(n), x = 1),
      pedigree = list(id = rownames(panel$M), sire = parents, dam = parents)
    ),
    result = list(variance_components = data.frame(
      component = c("animal", "residual"), estimate = c(1, 1)
    ))
  )
  hsquared::gwas(fit, panel$M[n:1L, , drop = FALSE], method = "single",
                 genome_wide = TRUE, n_permutations = 300L, seed = 20264200L,
                 alpha = 0.05)
}

# After gwas() initializes Julia, draw only the index permutations with the
# same Julia runtime. Do not read the engine's null statistics or fitted data.
scan_orders <- function(n) {
  JuliaCall::julia_eval(sprintf(
    paste0("let rng = Random.MersenneTwister(20264200); ",
           "reduce(hcat, [Random.randperm(rng, %d) for i in 1:300]) end"), n
  ))
}

check_scan_bridge <- function(scan, ref) {
  if (is.null(ref$calibration)) {
    stop("A permutation reference is required for the live comparison.")
  }
  if (anyDuplicated(names(scan)) || !identical(scan[["marker"]], ref$table$marker)) {
    stop("Unexpected gwas() marker IDs, order or duplicate columns.")
  }
  target <- ref$table
  target$genome_wide_p <- ref$calibration$p
  for (field in setdiff(names(target), "marker")) {
    x <- scan[[field]]
    if (!is.numeric(x) || length(x) != nrow(target) || any(!is.finite(x)) ||
        any(abs(x - target[[field]]) > 1e-10 * abs(target[[field]]) + 1e-14)) {
      stop("gwas() disagrees with the reference for ", field, ".")
    }
  }
  cal <- attr(scan, "calibration", exact = TRUE)
  metadata <- list(
    threshold_scale = "lod", n_replicates = length(ref$calibration$maxima),
    seed = 20264200L, alpha = 0.05, calibration_method = "permutation_addone",
    marker_panel_mode = "fixed", scan_method = "single"
  )
  if (!is.list(cal) || anyDuplicated(names(cal))) stop("Invalid gwas() calibration.")
  for (field in names(metadata)) {
    if (!identical(cal[[field]], metadata[[field]])) {
      stop("Unexpected gwas() calibration field ", field, ".")
    }
  }
  cutoff <- cal[["threshold"]]
  if (!is.numeric(cutoff) || length(cutoff) != 1L || !is.finite(cutoff) ||
      !isTRUE(all.equal(cutoff, ref$calibration$threshold, tolerance = 1e-10))) {
    stop("gwas() returned a different LOD threshold.")
  }
  invisible(TRUE)
}

read_plink_scan <- function(path) {
  utils::read.delim(path, check.names = FALSE, colClasses = c(ID = "character"),
                    na.strings = "", stringsAsFactors = FALSE)
}

# PLINK prints six significant digits. Check every field against the unrounded
# regression, including PLINK's two-sided Student t probability, not a Wald p.
check_plink_scan <- function(report, panel, ref, k = 1L) {
  n <- nrow(panel$M)
  ids <- colnames(panel$M)
  target <- list(
    A1_FREQ = colMeans(panel$M) / 2, BETA = ref$effect[, k], SE = ref$se[, k],
    T_STAT = ref$t_stat[, k],
    P = 2 * stats::pt(-abs(ref$t_stat[, k]), df = n - 2L)
  )
  fields <- list("#CHROM" = 1L, POS = seq_along(ids), REF = "A", ALT = "C",
                 "PROVISIONAL_REF?" = "N", A1 = "C", OMITTED = "A",
                 TEST = "ADD", OBS_CT = n, ERRCODE = ".")
  required <- c("ID", names(fields), names(target))
  if (anyDuplicated(names(report)) || !all(required %in% names(report))) {
    stop("PLINK report has missing or duplicate columns.")
  }
  if (anyDuplicated(report$ID) || !setequal(report$ID, ids)) {
    stop("PLINK ID must match every marker exactly once.")
  }
  report <- report[match(ids, report$ID), , drop = FALSE]
  for (field in names(fields)) {
    if (!isTRUE(all(report[[field]] == fields[[field]]))) {
      stop("Unexpected PLINK ", field, " in ", colnames(ref$Y)[k], ".")
    }
  }
  for (field in names(target)) {
    x <- report[[field]]
    expected <- target[[field]]
    if (!is.numeric(x) || any(!is.finite(x)) ||
        any(abs(x - expected) > 5e-6 * abs(expected) + 1e-12)) {
      stop("PLINK ", field, " disagrees with the regression for ", colnames(ref$Y)[k], ".")
    }
  }
  report
}

# Use one VCF and one quantitative phenotype per permutation. This compares
# identical permutations without requiring PLINK and Julia to share an RNG.
write_plink_panel <- function(panel, ref, path) {
  M <- panel$M
  header <- c("#CHROM", "POS", "ID", "REF", "ALT", "QUAL", "FILTER", "INFO", "FORMAT")
  rows <- vapply(seq_len(ncol(M)), function(j) {
    gt <- c("0/0", "0/1", "1/1")[M[, j] + 1L]
    paste(c(1, j, colnames(M)[j], "A", "C", ".", "PASS", ".", "GT", gt),
          collapse = "\t")
  }, character(1))
  writeLines(c(
    "##fileformat=VCFv4.2", "##contig=<ID=1>",
    '##FORMAT=<ID=GT,Number=1,Type=String,Description="Genotype">',
    paste(c(header, rownames(M)), collapse = "\t"), rows
  ), file.path(path, "panel.vcf"))
  ph <- ref$Y
  ph[] <- sprintf("%.17g", ph)
  utils::write.table(cbind("#IID" = rownames(M), ph), file.path(path, "panel.tsv"),
                     sep = "\t", quote = FALSE, row.names = FALSE)
}

plink_calibration <- function(t_stat, panel) {
  df <- length(panel$y) - 2L
  total <- sum((panel$y - mean(panel$y))^2)
  # Invert PLINK's per-regression t statistic to get S on Julia's unit scale.
  ss <- total * t_stat^2 / (df + t_stat^2)
  scan_calibration(ss, total, df)
}

run_plink_scan <- function(panel, ref, plink = Sys.getenv("PLINK2", "plink2")) {
  if (!nzchar(Sys.which(plink))) {
    stop("PLINK 2 executable missing. Set PLINK2 to its path.")
  }
  path <- tempfile("hsquared-plink-")
  if (!dir.create(path)) stop("Could not create the PLINK working directory.")
  on.exit(unlink(path, recursive = TRUE), add = TRUE)
  write_plink_panel(panel, ref, path)
  prefix <- file.path(path, "scan")
  log <- system2(plink, c(
    "--vcf", shQuote(file.path(path, "panel.vcf")),
    "--pheno", shQuote(file.path(path, "panel.tsv")),
    "--glm", "omit-ref", "allow-no-covars", "--threads", "1",
    "--memory", "640", "--out", shQuote(prefix)
  ), stdout = TRUE, stderr = TRUE)
  if (!is.null(attr(log, "status"))) {
    stop("PLINK 2 failed:\n", paste(log, collapse = "\n"))
  }
  t_stat <- matrix(NA_real_, ncol(panel$M), ncol(ref$Y))
  for (k in seq_len(ncol(ref$Y))) {
    file <- paste0(prefix, ".", colnames(ref$Y)[k], ".glm.linear")
    tab <- check_plink_scan(read_plink_scan(file), panel, ref, k)
    if (k == 1L) observed <- tab
    t_stat[, k] <- tab$T_STAT
  }
  if (ncol(t_stat) > 1L) {
    cal <- plink_calibration(t_stat, panel)
    if (!identical(cal$p, ref$calibration$p)) {
      stop("PLINK replay changed the add-one counts. Check for rounded ties.")
    }
    # A six-significant-digit statistic incurs up to twice its relative
    # printing error on squaring. Also check all per-permutation maxima.
    if (any(abs(cal$maxima - ref$calibration$maxima) > 1.1e-5 * ref$calibration$maxima) ||
        abs(cal$threshold / ref$calibration$threshold - 1) > 1.1e-5) {
      stop("PLINK replay changed the null maxima or LOD threshold.")
    }
    message(sprintf("PLINK replay matched all %d maxima. LOD cutoff %.8f.",
                    length(cal$maxima), cal$threshold))
  }
  message(log[1L])
  observed
}
