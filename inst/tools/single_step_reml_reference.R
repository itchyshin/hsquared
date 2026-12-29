# Dense, small-pedigree reference for the single-step bridge (designs 25 and 27).
# Inputs come from the study, never from the Julia fit or its bridge payload.
ss_pedigree <- function(ped, group = NULL, Gamma = NULL) {
  ids <- as.character(ped$id)
  parents <- cbind(as.character(ped$sire), as.character(ped$dam))
  missing <- is.na(parents)
  if (anyNA(ids) || anyDuplicated(ids) || !all(parents[!missing] %in% ids)) {
    stop("Check pedigree IDs and parent IDs.")
  }

  # Index zero-relationship unknown parents with one extra row. With Gamma,
  # both missing parents of an animal use its named metafounder instead.
  if (is.null(Gamma)) {
    Gamma <- matrix(0, 1, 1)
    base <- rep(1L, length(ids))
  } else {
    labels <- rownames(Gamma)
    base <- match(group[ids], labels)
    needed <- rowSums(missing) > 0
    if (!isSymmetric(Gamma) || is.null(labels) || anyDuplicated(labels) ||
        anyDuplicated(names(group)) || length(base) != length(ids) ||
        anyNA(base[needed]) || !setequal(labels, group[ids[needed]]) ||
        min(eigen(Gamma, symmetric = TRUE, only.values = TRUE)$values) < -1e-10) {
      stop("Check founder group labels and their covariance matrix.")
    }
  }
  m <- nrow(Gamma)
  animals <- m + seq_along(ids)
  idx <- matrix(m + match(parents, ids), ncol = 2)
  idx[missing] <- base[row(idx)[missing]]
  A <- matrix(0, m + length(ids), m + length(ids))
  A[seq_len(m), seq_len(m)] <- Gamma
  done <- seq_len(m)
  todo <- seq_along(ids)
  while (length(todo)) {
    ready <- todo[idx[todo, 1] %in% done & idx[todo, 2] %in% done]
    if (!length(ready)) stop("Check the pedigree for a cycle.")
    for (i in ready) {
      k <- animals[i]
      s <- idx[i, 1]
      d <- idx[i, 2]
      A[k, done] <- A[done, k] <- (A[s, done] + A[d, done]) / 2
      A[k, k] <- 1 + A[s, d] / 2
      done <- c(done, k)
    }
    todo <- setdiff(todo, ready)
  }
  A <- A[animals, animals, drop = FALSE]
  dimnames(A) <- list(ids, ids)
  A
}

ss_relationship <- function(A, markers, tau, omega, blend_weight, ridge) {
  g <- rownames(markers)
  if (is.null(g) || anyDuplicated(g) || !all(g %in% rownames(A)) ||
      !all(is.finite(markers)) || any(markers < 0 | markers > 2)) {
    stop("Check marker dosages and unique animal IDs against the pedigree.")
  }
  if (!all(is.finite(c(tau, omega, blend_weight, ridge))) ||
      tau <= 0 || omega < 0 || blend_weight < 0 || blend_weight > 1 || ridge < 0) {
    stop("Check tau, omega, blend_weight and ridge.")
  }
  if (blend_weight == 0 && ridge == 0) {
    stop("Sample centring makes G singular. Use positive ridge or blend_weight.")
  }
  p <- colMeans(markers) / 2
  denominator <- sum(2 * p * (1 - p))
  if (denominator <= 0) stop("Supply at least one polymorphic marker.")
  G <- tcrossprod(scale(markers, scale = FALSE)) / denominator
  A22 <- A[g, g, drop = FALSE]
  W <- (1 - blend_weight) * G + blend_weight * A22
  diag(W) <- diag(W) + ridge

  # Keep the pedigree conditional distribution given the genotyped animals.
  # Replace just their marginal covariance. The resulting joint precision
  # adds tau W^-1 - omega A22^-1 on those IDs (including noncontiguous rows).
  inverse <- function(x) chol2inv(chol(x))
  Q22 <- inverse(A22)
  C <- inverse(tau * inverse(W) + (1 - omega) * Q22)
  B <- A[, g, drop = FALSE] %*% Q22
  H <- A + tcrossprod(B %*% (C - A22), B)
  (H + t(H)) / 2
}

ss_reference <- function(z, mf) {
  if (mf && (is.null(z$Gamma) || is.null(z$group))) {
    stop("The metafounder comparison requires both group and Gamma.")
  }
  A <- if (mf) ss_pedigree(z$ped, z$group, z$Gamma) else ss_pedigree(z$ped)
  H <- ss_relationship(A, z$markers, z$tau, z$omega, z$blend_weight, z$ridge)
  id <- as.character(z$data$id)
  X <- stats::model.matrix(~ x, z$data)
  y <- z$data$y
  n <- length(y)
  df <- n - ncol(X)
  design <- qr(X)
  if (anyNA(match(id, rownames(H))) || nrow(X) != n || !all(is.finite(y)) ||
      df < 2 || design$rank != ncol(X)) {
    stop("Check record IDs, responses and fixed-effect rank.")
  }

  # Project out X. In this orthonormal basis the error contrasts have
  # independent variances s * (1 - h + h * lambda). Profile s analytically.
  Q <- qr.Q(design, complete = TRUE)[, -seq_len(ncol(X)), drop = FALSE]
  K <- H[id, id]
  eig <- eigen(crossprod(Q, K %*% Q), symmetric = TRUE)
  U <- Q %*% eig$vectors
  u <- drop(crossprod(U, y))
  lambda <- pmax(0, eig$values)
  if (diff(range(lambda)) < 1e-10 || sum(u^2) <= .Machine$double.eps * sum(y^2)) {
    stop("Variance components are unidentified in these error contrasts.")
  }
  deviance <- function(h) {
    w <- 1 - h + h * lambda
    df * log(sum(u^2 / w) / df) + sum(log(w))
  }
  opt <- stats::optimize(deviance, c(0, 1), tol = 1e-12)
  h <- opt$minimum
  if (h < 1e-7 || h > 1 - 1e-7 || opt$objective >= deviance(0)) {
    stop("The study requires an interior REML optimum.")
  }
  w <- 1 - h + h * lambda
  s <- sum(u^2 / w) / df
  va <- s * h
  ve <- s * (1 - h)
  # Include the design determinant to match the package REML convention.
  loglik <- -0.5 * (opt$objective + df * (1 + log(2 * pi)) +
    as.numeric(determinant(crossprod(X))$modulus))

  # P = U diag(1 / (s*w)) U'. Prediction error includes fixed-effect
  # uncertainty. Each reliability uses its own prior variance va * H_ii.
  Py <- drop(U %*% (u / (s * w)))
  VPy <- va * drop(K %*% Py) + ve * Py
  beta <- qr.coef(design, y - VPy)
  D <- va * H[, id]
  ebv <- drop(D %*% Py)
  pev <- va * diag(H) - rowSums(sweep(D %*% U, 2, sqrt(s * w), "/")^2)
  fitted <- as.numeric(X %*% beta) + unname(ebv[id])
  list(A = A, H = H, va = va, ve = ve, loglik = loglik, beta = beta,
       ebv = ebv, pev = pev, reliability = 1 - pev / (va * diag(H)),
       fitted = fitted, residuals = unname(y) - fitted)
}

# Never compare matched subsets or recycle a short result. Only record-level
# vectors are positional. The bridge must preserve the input record order.
ss_errors <- function(expected, actual, label, tolerance = 1e-5) {
  ids <- names(expected)
  if (!is.numeric(actual) || !length(expected) || length(expected) != length(actual) ||
      !all(is.finite(expected)) || !all(is.finite(actual))) {
    stop(label, " needs complete, finite results.")
  }
  if (!is.null(ids)) {
    if (anyNA(ids) || anyDuplicated(ids) || !setequal(names(actual), ids)) {
      stop(label, " needs exactly one value per expected ID.")
    }
    actual <- actual[ids]
  }
  error <- max(abs(expected - actual))
  if (error > tolerance) stop(label, " maximum absolute error ", signif(error, 5))
  error
}
