# Independent R reference for the two balanced, complete bivariate REML
# studies in data-raw/. This is a small-fixture check, not a fitting backend.
# A uses animal IDs on both axes. X is the same design for each trait.
mv_reml_reference <- function(Y, X, id, A, permanent = FALSE, at = NULL) {
  check <- function(ok, msg) if (!isTRUE(ok)) stop(msg, call. = FALSE)
  valid <- function(x) is.matrix(x) && is.numeric(x) && all(is.finite(x))
  labelled <- function(x) !is.null(x) && !anyNA(x) && all(nzchar(x)) && !anyDuplicated(x)
  check(valid(Y) && ncol(Y) == 2L && valid(X) && valid(A),
    "Need finite complete bivariate Y, X and A matrices.")
  n <- nrow(Y)
  p <- ncol(X)
  q <- nrow(A)
  ids <- rownames(A)
  traits <- colnames(Y)
  check(n == nrow(X) && length(id) == n && p > 0L && p < n,
    "Check the records in X, Y and id.")
  check(labelled(traits) && labelled(colnames(X)) && labelled(ids) &&
    identical(ids, colnames(A)), "Missing, duplicated or inconsistent matrix labels.")
  check(isSymmetric(A) && qr(X)$rank == p, "Need symmetric A and full-rank X.")
  i <- match(id, ids)
  counts <- tabulate(i, q)
  r <- counts[1L]
  check(!anyNA(i) && r > 1L && all(counts == r),
    "Need balanced repeated records for every animal in A.")
  Z <- diag(q)[i, , drop = FALSE]
  eig <- eigen(A, symmetric = TRUE)
  check(all(eig$values > 0), "A must be positive definite.")

  # REML sees the kernels only after projecting out the fixed effects.
  # In particular, an exchangeable A with an intercept cannot separate
  # animal from permanent environment, even when A is not the identity.
  if (is.null(at)) {
    S <- crossprod(qr.Q(qr(X), complete = TRUE)[, -seq_len(p), drop = FALSE], Z)
    kernels <- cbind(c(tcrossprod(S %*% A, S)), c(diag(n - p)))
    if (permanent) kernels <- cbind(kernels, c(tcrossprod(S)))
    check(qr(kernels)$rank == ncol(kernels), "Variance components are not identifiable.")
  }

  # The first q columns of Q are rotated animal means. On these columns
  # Z A Z' has eigenvalues r * lambda and Z Z' has eigenvalues r. Both
  # kernels vanish on the remaining within-animal contrasts. Thus each
  # rotated row has a 2 x 2 covariance R + a[i] G + b[i] P.
  Q <- cbind(Z %*% eig$vectors / sqrt(r), qr.Q(qr(Z), complete = TRUE)[, -seq_len(q)])
  a <- c(r * eig$values, numeric(n - q))
  b <- rep(c(r, 0), c(q, n - q))
  x <- crossprod(Q, X)
  y <- crossprod(Q, Y)
  zeros <- matrix(0, n, p)
  first <- cbind(x, zeros, y[, 1L])
  second <- cbind(zeros, x, y[, 2L])
  k <- 2L * p

  evaluate <- function(blocks, details = FALSE) {
    G <- blocks$G0
    R <- blocks$R0
    P <- if (permanent) blocks$P0 else matrix(0, 2L, 2L)
    entry <- function(j) R[j] + a * G[j] + b * P[j]
    # Whiten each pair by its lower triangular Cholesky factor.
    l11 <- sqrt(entry(1L))
    l21 <- entry(2L) / l11
    pivot <- entry(4L) - l21^2
    if (!details && any(pivot <= 0)) return(Inf)
    l22 <- sqrt(pivot)
    w1 <- first / l11
    w <- rbind(w1, (second - w1 * l21) / l22)
    fit <- stats::lm.fit(w[, seq_len(k), drop = FALSE], w[, k + 1L])
    if (!details && fit$rank != k) return(Inf)
    check(fit$rank == k, "Rank loss in the whitened fixed design.")
    ll <- -sum(log(l11) + log(l22)) - sum(log(abs(diag(fit$qr$qr)))) -
      .5 * ((2L * n - k) * log(2 * pi) + sum(fit$residuals^2))
    if (!details) return(-ll)

    # Undo the transpose solve to recover Z' V^-1 (y - X beta).
    e <- matrix(fit$residuals, n, 2L)
    s2 <- e[, 2L] / l22
    s1 <- (e[, 1L] - l21 * s2) / l11
    score <- crossprod(Z, Q %*% cbind(s1, s2))
    dimnames(G) <- dimnames(R) <- dimnames(P) <- list(traits, traits)
    dimnames(score) <- list(ids, traits)
    total <- diag(G + P + R)
    ans <- list(
      G0 = G, R0 = R, beta = matrix(fit$coefficients, p, 2L,
        dimnames = list(colnames(X), traits)),
      h2 = diag(G) / total, ebv = A %*% score %*% G, loglik = ll
    )
    if (permanent) {
      ans$P0 <- P
      ans$pe <- score %*% P
      ans$repeatability <- diag(G + P) / total
    }
    ans
  }

  if (!is.null(at)) {
    keys <- c("G0", "R0", if (permanent) "P0")
    check(setequal(names(at), keys) && length(at) == length(keys),
      "Supply exactly one covariance for each model term.")
    for (key in keys) {
      M <- at[[key]]
      check(valid(M) && identical(dim(M), c(2L, 2L)) && isSymmetric(M) &&
        (is.null(dimnames(M)) || identical(rownames(M), traits)) &&
        all(diag(M) >= 0), paste("Invalid covariance", key))
      bound <- prod(sqrt(diag(M)))
      check(if (key == "R0") abs(M[1, 2]) < bound * (1 - 1e-12) else
        abs(M[1, 2]) <= bound * (1 + 1e-12), paste("Invalid covariance", key))
    }
    return(evaluate(at, TRUE))
  }

  # Separate triangular factors permit a rank-one P at the optimum.
  # The residual factor must remain nonsingular. Start from the data alone.
  unpack <- function(z) {
    z[c(4L, 6L)] <- exp(z[c(4L, 6L)])
    block <- function(j) tcrossprod(matrix(c(z[j], z[j + 1L], 0, z[j + 2L]), 2L))
    out <- list(G0 = block(1L), R0 = block(4L))
    if (permanent) out$P0 <- block(7L)
    out
  }
  m <- if (permanent) 3L else 2L
  sd0 <- apply(Y, 2L, stats::sd) / sqrt(m)
  check(all(sd0 > 0), "Need variation in each trait.")
  start <- rep(c(sd0[1L], 0, sd0[2L]), m)
  start[c(4L, 6L)] <- log(sd0)
  lower <- rep(c(0, -Inf, 0), m)
  lower[c(4L, 6L)] <- -Inf
  # A one-sided derivative loses precision where a factor diagonal is
  # near zero. Its square is well defined on either side of that boundary.
  objective <- function(z) evaluate(unpack(z))
  gradient <- function(z) {
    vapply(seq_along(z), function(j) {
      step <- numeric(length(z))
      step[j] <- .Machine$double.eps^(1 / 3) * max(1, abs(z[j]))
      (objective(z + step) - objective(z - step)) / (2 * step[j])
    }, numeric(1))
  }
  opt <- stats::nlminb(start, objective, gradient, lower = lower,
    control = list(rel.tol = 1e-12, sing.tol = 1e-16, eval.max = 1000L, iter.max = 500L))
  check(opt$convergence == 0L, paste("REML reference did not converge.", opt$message))
  evaluate(unpack(opt$par), TRUE)
}
