# Optional diagnostic for small Gaussian pedigree fits. See the multivariate
# article. The fitted variance components are treated as known throughout.
with_multivariate_pev <- function(object, max_dense_cells = 1e6) {
  fail <- function(...) stop(..., call. = FALSE)
  if (!inherits(object, "hsquared_fit")) fail("Supply an hsquared_fit.")
  p <- object$payload
  result <- object$result
  target <- object$spec$target
  pe <- identical(target, "multivariate_repeatability")
  if ((!pe && !identical(target, "multivariate")) ||
      !identical(p$family, "gaussian") ||
      !identical(p$relationship_source, "pedigree") ||
      !is.null(p$Ainv) || !is.null(p$Gamma)) {
    fail("Use a Gaussian multivariate pedigree fit with animal() and optional permanent().")
  }
  if (!isTRUE(result$converged)) fail("Check fit_diagnostics() for a converged fit.")
  if (!is.null(result$prediction_error_variance) || !is.null(result$reliability)) {
    fail("This fit already contains prediction error variances or reliability.")
  }

  Y <- p$Y
  X <- p$X
  ids <- p$ids
  traits <- p$metadata$trait_names
  n <- nrow(Y)
  k <- ncol(Y)
  q <- length(ids)
  valid_keys <- function(x) {
    is.character(x) && !anyNA(x) && all(nzchar(x)) && !anyDuplicated(x)
  }
  if (!is.matrix(Y) || !is.numeric(Y) || k < 2L || n < 1L ||
      any(is.infinite(Y)) || any(is.nan(Y)) ||
      !is.matrix(X) || !is.numeric(X) || nrow(X) != n || !all(is.finite(X)) ||
      !valid_keys(traits) || length(traits) != k || !valid_keys(ids) || !q) {
    fail("Check the response, fixed design, trait names and animal IDs in the fit.")
  }
  # Include the unobserved cells and both random blocks before allocating.
  width <- as.double(k) * (n + (1 + pe) * q)
  if (!is.numeric(max_dense_cells) || length(max_dense_cells) != 1L ||
      !is.finite(max_dense_cells) || width^2 > max_dense_cells) {
    fail("The multivariate PEV calculation exceeds max_dense_cells. Use a smaller fit.")
  }
  keep <- !is.na(as.vector(Y))
  if (sum(keep) <= k * ncol(X)) fail("No residual contrasts remain for prediction.")

  # Use the actual incidence columns, including animals with no records.
  i <- match(p$metadata$observed_ids, ids)
  if (length(i) != n || anyNA(i) || !identical(colnames(p$Z), ids) ||
      !identical(dim(p$Z), c(n, q)) ||
      !isTRUE(all(as.matrix(p$Z) == diag(q)[i, , drop = FALSE]))) {
    fail("Check the pedigree IDs and the animal incidence matrix.")
  }
  blocks <- p$random_effects
  valid_block <- function(block, name, type, status) {
    identical(block$name, name) && identical(block$type, type) &&
      identical(block$relmat_status, status) && is.null(block$relmat_inverse) &&
      identical(block$Z, p$Z)
  }
  # Older payloads label the permanent block by first observed occurrence,
  # even though its Z has one named column per pedigree member.
  valid_permanent <- function(block) {
    valid_block(block, "permanent", "iid", "identity") &&
      (identical(block$ids, ids) ||
         identical(block$ids, unique(p$metadata$observed_ids)))
  }
  if (length(blocks) != 1L + pe ||
      !valid_block(blocks[[1L]], "animal", "pedigree", "build_in_julia") ||
      !identical(blocks[[1L]]$ids, ids) ||
      (pe && !valid_permanent(blocks[[2L]])) ||
      (!pe && !is.null(result$permanent_covariance))) {
    fail("The random effects must use the same animal incidence matrix.")
  }
  bv <- result$breeding_values
  index <- match(bv$id, ids) + q * (match(bv$trait, traits) - 1L)
  if (!is.data.frame(bv) || !is.numeric(bv$value) || !all(is.finite(bv$value)) ||
      length(index) != q * k || anyNA(index) || anyDuplicated(index)) {
    fail("Expected one finite breeding value per animal and trait.")
  }

  # Tabular recursion for the lower factor of A. Parent index 0 is unknown.
  ped <- p$pedigree
  valid_parent <- function(index, labels) {
    is.numeric(index) && length(index) == q && !anyNA(index) &&
      all(index == floor(index) & index >= 0 & index < seq_len(q)) &&
      identical(c(NA_character_, ids)[index + 1L], as.character(labels))
  }
  if (!identical(ped$id, ids) || !identical(blocks[[1L]]$pedigree, ped) ||
      !valid_parent(ped$sire_index, ped$sire) ||
      !valid_parent(ped$dam_index, ped$dam)) {
    fail("Check pedigree order and parent indices in the fitted payload.")
  }
  parents <- cbind(ped$sire_index, ped$dam_index)
  LA <- matrix(0, q, q)
  for (j in seq_len(q)) {
    rows <- LA[parents[j, ], , drop = FALSE]
    LA[j, ] <- colSums(rows) / 2
    LA[j, j] <- sqrt(1 - sum(rows^2) / 4)
  }

  # Scale traits before factoring. G and the permanent covariance may be
  # singular. Factor correlations so small variance components keep their scale.
  root <- function(M, label, positive = FALSE) {
    if (!is.matrix(M) || !is.numeric(M) || !all(is.finite(M)) ||
        !identical(rownames(M), traits) || !identical(colnames(M), traits) ||
        any(diag(M) < 0) || (positive && any(diag(M) == 0))) {
      fail("Check the ", label, " covariance and its trait labels and variances.")
    }
    s <- sqrt(diag(M))
    if (any(M[s == 0, ] != 0) || any(M[, s == 0] != 0)) {
      fail("A trait with zero variance must have zero ", label, " covariances.")
    }
    s[s == 0] <- 1
    C <- t(t(M / s) / s)
    if (!isSymmetric(C, tol = 1e-12)) fail("Asymmetric ", label, " covariance.")
    ev <- eigen(C, symmetric = TRUE)
    if (min(ev$values) < -1e-12) fail("Indefinite ", label, " covariance.")
    s * sweep(ev$vectors, 2L, sqrt(pmax(ev$values, 0)), "*")
  }
  G <- result$genetic_covariance
  R <- result$residual_covariance
  LG <- root(G, "genetic", positive = TRUE)
  LR <- root(R, "residual", positive = TRUE)
  LE <- if (pe) root(result$permanent_covariance, "permanent")
  scales <- sqrt(pmax(
    diag(G), diag(R), if (pe) diag(result$permanent_covariance) else 0
  ))

  # Write u = H w and y = X b + B w for independent unit-variance w.
  # Trait-major stacking matches as.vector(Y). Mask rows only, since a
  # missing measurement may share residual noise with an observed trait.
  L <- kronecker(LG, LA)
  B <- kronecker(LG / scales, LA[i, , drop = FALSE])
  if (pe) B <- cbind(B, kronecker(LE / scales, diag(q)[i, , drop = FALSE]))
  B <- cbind(B, kronecker(LR / scales, diag(n)))
  Ht <- rbind(t(L), matrix(0, width - nrow(L), nrow(L)))
  contrasts <- cbind(as.vector(sweep(Y, 2L, scales, "/")), B)[keep, , drop = FALSE]
  if (ncol(X)) {
    design <- kronecker(diag(k), X)[keep, , drop = FALSE]
    fixed <- qr(design)
    if (fixed$rank < ncol(design)) fail("Rank-deficient observed fixed design.")
    contrasts <- qr.qty(fixed, contrasts)[-seq_len(fixed$rank), , drop = FALSE]
  }

  # Project H onto the row space of the error contrasts. Its orthogonal
  # complement is prediction error, including uncertainty in fixed effects.
  # Compute the two norms separately to retain precision at both endpoints.
  basis <- qr(t(contrasts[, -1L, drop = FALSE]))
  if (basis$rank != nrow(contrasts)) fail("Singular covariance of residual contrasts.")
  coords <- qr.qty(basis, Ht)
  observed <- seq_len(basis$rank)
  explained <- coords[observed, , drop = FALSE]
  gain <- colSums(explained^2)
  error <- colSums(coords[-observed, , drop = FALSE]^2)
  prior <- as.vector(outer(rowSums(LA^2), diag(G)))
  if (any(!is.finite(prior)) || any(abs((gain + error) / prior - 1) > 1e-10)) {
    fail("Prediction variance does not reconcile with the pedigree variance.")
  }

  # Refuse stale payloads or label permutations instead of silently attaching
  # plausible variances to a different set of predictions.
  z <- forwardsolve(t(qr.R(basis)), contrasts[basis$pivot, 1L])
  predicted <- as.vector(crossprod(explained, z))
  if (any(abs(predicted[index] - bv$value) > 1e-7 * sqrt(prior[index]))) {
    fail("The fitted breeding values disagree with the observed pedigree model.")
  }
  table <- bv[c("id", "trait")]
  result$prediction_error_variance <- cbind(table, value = error[index])
  result$reliability <- cbind(table, value = (gain / (gain + error))[index])
  result$prediction_error_method <- "R multivariate pedigree projection at fitted covariances"
  object$result <- result
  object
}
