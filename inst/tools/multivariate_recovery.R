# The recorded design has 420 animals and one complete pair per animal.
# Its observation and breeding-value covariance matrices are each 840^2.
# Limit the opt-in allowance to this design, independent of the data passed.
mv_recovery_control <- function() {
  hsquared::hs_control(
    engine = "julia",
    engine_control = list(
      target = "multivariate",
      initial = list(G0 = diag(2), R0 = diag(2)),
      max_dense_cells = 2 * (420 * 2)^2
    )
  )
}

# Scoring for the two-trait recovery study. Never estimate accuracy on a
# subset of the simulated animals or rely on the order of extractor rows.
mv_ebv_matrix <- function(ebv, ids, traits) {
  i <- match(as.character(ebv[["id"]]), ids)
  j <- match(as.character(ebv[["trait"]]), traits)
  value <- ebv[["value"]]
  n <- length(ids) * length(traits)
  if (!is.data.frame(ebv) || nrow(ebv) != n ||
      length(i) != n || length(j) != n || anyNA(i) || anyNA(j) ||
      anyDuplicated(cbind(i, j), MARGIN = 1L) ||
      !is.numeric(value) || length(value) != n || any(!is.finite(value))) {
    stop("Expected one finite EBV per animal and trait.", call. = FALSE)
  }
  out <- matrix(NA_real_, length(ids), length(traits), dimnames = list(ids, traits))
  out[cbind(i, j)] <- value
  out
}

mv_recovery_score <- function(fit, truth) {
  converged <- fit$result[["converged"]]
  if (identical(converged, FALSE)) {
    return(NULL)
  }
  if (!isTRUE(converged)) {
    stop("The engine must report a logical converged flag.", call. = FALSE)
  }

  ids <- rownames(truth)
  traits <- colnames(truth)
  valid_keys <- function(x) {
    !is.null(x) && !anyNA(x) && all(nzchar(x)) && !anyDuplicated(x)
  }
  if (!is.matrix(truth) || !is.numeric(truth) || ncol(truth) != 2L ||
      nrow(truth) < 2L || !valid_keys(ids) || !valid_keys(traits) ||
      any(!is.finite(truth)) || any(apply(truth, 2L, stats::sd) == 0)) {
    stop("Recovery truth needs two finite, varying traits and unique names.")
  }
  bv <- mv_ebv_matrix(hsquared::breeding_values(fit), ids, traits)
  if (any(apply(bv, 2L, stats::sd) == 0)) {
    stop("A constant EBV has undefined accuracy.", call. = FALSE)
  }
  accuracy <- diag(stats::cor(bv, truth))

  align <- function(x, field) {
    if (!is.matrix(x) || !is.numeric(x) || !identical(dim(x), c(2L, 2L)) ||
        !setequal(rownames(x), traits) || !setequal(colnames(x), traits) ||
        any(!is.finite(x))) {
      stop(field, " must be a finite matrix keyed by both traits.", call. = FALSE)
    }
    x <- x[traits, traits, drop = FALSE]
    # For two traits the determinant condition reduces to |cov| <= sd1 * sd2.
    # Allow exact rank-one boundaries and floating-point roundoff.
    if (!isSymmetric(x) || any(diag(x) <= 0) ||
        abs(x[1, 2]) > prod(sqrt(diag(x))) * (1 + sqrt(.Machine$double.eps))) {
      stop(field, " must be positive semidefinite with positive variances.",
           call. = FALSE)
    }
    x
  }
  G <- align(hsquared::genetic_covariance(fit), "G0")
  R <- align(hsquared::residual_covariance(fit), "R0")
  rg <- align(hsquared::genetic_correlation(fit), "genetic correlation")
  if (max(abs(rg - stats::cov2cor(G))) > 1e-8) {
    stop("Genetic correlation disagrees with G0.", call. = FALSE)
  }
  h <- hsquared::heritability(fit)
  h2 <- h$estimate[match(traits, h$trait)]
  if (nrow(h) != 2L || length(h2) != 2L || !is.numeric(h2) ||
      any(!is.finite(h2)) || max(abs(h2 - diag(G) / (diag(G) + diag(R)))) > 1e-8) {
    stop("Expected one heritability per trait consistent with G0 and R0.",
         call. = FALSE)
  }
  list(G0 = G, R0 = R, rg = rg[1, 2], h2 = h2, ebv_accuracy = accuracy)
}
