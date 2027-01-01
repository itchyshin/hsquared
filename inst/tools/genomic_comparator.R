# Offline checks for the genomic_gblup_snpblup_target packet. This is a small,
# dense, intercept-only comparator, separate from the package fitting paths.

genomic_target <- function(path) {
  # Read identifiers as text (including numeric-looking marker names). Match
  # each table by its own keys before any matrix operations or coercion.
  read_table <- function(file, key, columns = NULL, ids = NULL) {
    d <- utils::read.csv(
      file.path(path, paste0(file, ".csv")), check.names = FALSE,
      colClasses = "character", na.strings = character(), row.names = NULL,
      fill = FALSE
    )
    keys <- d[[key]]
    if (!nrow(d) || is.null(keys) || anyNA(keys) || any(!nzchar(trimws(keys))) ||
        anyDuplicated(keys) || anyDuplicated(names(d)) ||
        any(!nzchar(trimws(names(d)))) || !is.null(ids) && !setequal(keys, ids)) {
      stop(file, " needs unique, complete ", key, " labels.", call. = FALSE)
    }
    if (!is.null(columns) && !setequal(names(d), c(key, columns))) {
      stop(file, " has missing or unexpected columns.", call. = FALSE)
    }
    rownames(d) <- keys
    d[[key]] <- NULL
    if (!is.null(ids)) d <- d[ids, , drop = FALSE]
    if (!is.null(columns)) d <- d[, columns, drop = FALSE]
    d
  }
  numbers <- function(d, file) {
    values <- as.matrix(d)
    suppressWarnings(storage.mode(values) <- "double")
    if (!length(values) || any(!is.finite(values))) {
      stop(file, " needs finite numeric values.", call. = FALSE)
    }
    values
  }
  table_matrix <- function(file, key, columns = NULL, ids = NULL) {
    numbers(read_table(file, key, columns, ids), file)
  }

  phen <- table_matrix("phenotypes", "id", "y")
  ids <- rownames(phen)
  M <- table_matrix("markers", "id", ids = ids)
  if (any(!M %in% 0:2)) stop("Expected marker dosage 0, 1 or 2.", call. = FALSE)
  markers <- colnames(M)
  p <- table_matrix("allele_frequencies", "marker", "frequency", markers)[, 1]
  if (any(p < 0 | p > 1)) stop("Allele frequency outside [0, 1].", call. = FALSE)
  k <- 2 * sum(p * (1 - p))
  W <- sweep(M, 2, 2 * p, "-")
  meta <- read_table("expected_metadata", "key", "value")
  field <- function(key) {
    if (!key %in% rownames(meta)) stop("Missing metadata: ", key, call. = FALSE)
    meta[key, "value"]
  }
  positive <- function(key) {
    v <- suppressWarnings(as.numeric(field(key)))
    if (!is.finite(v) || v <= 0) stop("Invalid metadata: ", key, call. = FALSE)
    v
  }
  if (nrow(M) != 4L || ncol(M) != 6L ||
      field("method") != "vanraden1_supplied_frequencies" ||
      field("g_positive_definite") != "true" ||
      positive("n_records") != nrow(M) || positive("n_markers") != ncol(M)) {
    stop("Genomic metadata does not match the supplied-frequency fixture.", call. = FALSE)
  }
  if (k <= 0 || abs(k - positive("k")) > 1e-12) {
    stop("VanRaden scale disagrees with supplied frequencies.", call. = FALSE)
  }
  sigma_g2 <- positive("sigma_g2")
  sigma_e2 <- positive("sigma_e2")
  if (sigma_g2 != 2 || sigma_e2 != 1) {
    stop("Expected sigma_g2 = 2 and sigma_e2 = 1 for this fixture.", call. = FALSE)
  }
  beta <- table_matrix("expected_beta", "effect", "value")
  if (!identical(rownames(beta), "Intercept")) {
    stop("Expected one Intercept in expected_beta.", call. = FALSE)
  }
  bv <- table_matrix("expected_gebv", "id", c("gblup", "snp_blup"), ids)
  gap <- suppressWarnings(as.numeric(field("gblup_snp_blup_max_abs_gebv_diff")))
  if (!is.finite(gap) || gap < 0 ||
      abs(gap - max(abs(bv[, "gblup"] - bv[, "snp_blup"]))) > 1e-12) {
    stop("GBLUP and SNP-BLUP discrepancy disagrees with metadata.", call. = FALSE)
  }
  list(
    M = M, y = phen[, 1], p = p, W = W, k = k,
    sigma_g2 = sigma_g2, sigma_e2 = sigma_e2, lambda = sigma_e2 / sigma_g2,
    G = table_matrix("expected_genomic_relationship", "id", ids, ids),
    Ginv = table_matrix("expected_genomic_precision", "id", ids, ids),
    beta = beta[[1]], gblup = bv[, "gblup"], snp_blup = bv[, "snp_blup"],
    effects = table_matrix("expected_marker_effects", "marker", "effect", markers)[, 1]
  )
}

# Absolute bands from the genomic comparator runbook (2026-06-22). Check the
# two intercepts, the two prediction vectors and every marker, including
# directions that W annihilates. A high correlation alone cannot pass.
genomic_error <- function(label, value, target, tolerance) {
  if (!is.numeric(value) || !identical(dim(value), dim(target)) ||
      length(value) != length(target) || any(!is.finite(value))) {
    stop(label, " has invalid dimensions or values.", call. = FALSE)
  }
  if (is.matrix(target)) {
    if (!identical(dimnames(value), dimnames(target))) {
      stop(label, " has mismatched axes.", call. = FALSE)
    }
  } else if (!is.null(names(target))) {
    if (!setequal(names(value), names(target))) {
      stop(label, " has mismatched labels.", call. = FALSE)
    }
    value <- value[names(target)]
  }
  error <- max(abs(value - target))
  if (error > tolerance) {
    stop(label, " maximum absolute error ", signif(error, 5),
         " exceeds ", tolerance, ".", call. = FALSE)
  }
  error
}

genomic_predictions <- function(x, G, beta_g, gblup, beta_m, effects) {
  errors <- c(
    G = genomic_error("relationship", G, x$G, 1e-10),
    Ginv = genomic_error("precision", solve(G), x$Ginv, 1e-8),
    beta_g = genomic_error("GBLUP intercept", beta_g, x$beta, 1e-6),
    beta_m = genomic_error("SNP-BLUP intercept", beta_m, x$beta, 1e-6),
    gblup = genomic_error("GBLUP", gblup, x$gblup, 1e-6),
    effects = genomic_error("marker effects", effects, x$effects, 1e-6)
  )
  effects <- effects[colnames(x$W)]
  gblup <- gblup[names(x$y)]
  snp <- drop(x$W %*% effects)
  errors <- c(
    errors,
    snp_blup = genomic_error("SNP-BLUP", snp, x$snp_blup, 1e-6),
    routes = genomic_error("GBLUP vs SNP-BLUP", snp, gblup, 1e-8)
  )
  list(beta = beta_g, gblup = gblup, snp_blup = snp, effects = effects, errors = errors)
}

genomic_reference <- function(x) {
  G <- tcrossprod(x$W) / x$k
  if (inherits(try(chol(G), silent = TRUE), "try-error")) {
    stop("The supplied-frequency relationship must be positive definite.", call. = FALSE)
  }
  # Henderson equations with Z = I. The marker solve instead uses augmented
  # least squares. Var(a_j) = sigma_g2 / k, so the ridge penalty is k * lambda.
  n <- nrow(x$M)
  m <- ncol(x$M)
  C <- rbind(c(n, rep(1, n)), cbind(1, diag(n) + x$lambda * solve(G)))
  u <- solve(C, c(sum(x$y), x$y))
  design <- rbind(cbind(1, x$W), cbind(0, diag(m) * sqrt(x$lambda * x$k)))
  a <- qr.solve(design, c(x$y, numeric(m)))
  genomic_predictions(x, G, u[[1]], u[-1], a[[1]], a[-1])
}

# A.mat estimates p from its inputs. For this fixture 20 allele copies per
# marker suffice to represent every supplied frequency exactly. Add the missing
# counts in six construction-only rows, then use only the original block of G.
genomic_frequency_panel <- function(x) {
  extra <- 10L - nrow(x$M)
  counts <- 20 * x$p - colSums(x$M)
  if (extra <= 0 || any(abs(counts - round(counts)) > 1e-12 |
                        counts < 0 | counts > 2 * extra)) {
    stop("Cannot realize the supplied frequencies in ten diploids.", call. = FALSE)
  }
  pad <- outer(2 * (seq_len(extra) - 1), round(counts), function(i, n) {
    pmax(0, pmin(2, n - i))
  })
  panel <- rbind(x$M, pad)
  rownames(panel) <- make.unique(c(rownames(x$M), paste0(".panel", seq_len(extra))))
  panel
}

genomic_rrblup <- function(x) {
  ids <- names(x$y)
  panel <- genomic_frequency_panel(x)
  G <- rrBLUP::A.mat(panel - 1)[ids, ids, drop = FALSE]
  # mixed.solve estimates the overall variance even with tight bounds. Match
  # the prediction penalty, never treat the estimated variances as supplied.
  fit <- function(lambda, ...) {
    bounds <- lambda * c(1 - 1e-12, 1 + 1e-12)
    result <- rrBLUP::mixed.solve(y = x$y, bounds = bounds, ...)
    ratio <- result$Ve / result$Vu
    if (!is.finite(ratio) || abs(ratio / lambda - 1) > 2e-12) {
      stop("rrBLUP missed the required variance ratio.", call. = FALSE)
    }
    result
  }
  g <- fit(x$lambda, K = G)
  a <- fit(x$lambda * x$k, Z = x$W)
  # mixed.solve returns one-dimensional arrays with the random-effect IDs
  # on the first dimension. Keep the IDs when dropping the array attribute.
  values <- function(fit) stats::setNames(as.numeric(fit$u), rownames(fit$u))
  predictions <- genomic_predictions(
    x, G, g$beta[[1]], values(g), a$beta[[1]], values(a)
  )
  predictions$ratios <- c(genomic = g$Ve / g$Vu, marker = a$Ve / a$Vu)
  predictions
}
