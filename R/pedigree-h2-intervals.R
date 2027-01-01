# Internal validation only (#410 and HSquared.jl #523). No extractor dispatch.
hs_pedigree_h2_fixture <- function(unrelated = FALSE) {
  id <- as.character(1:12)
  sex <- factor(rep(c("M", "F"), 6), levels = c("F", "M"))
  y <- c(12, 10.6, 10.1, 9.5, 12.3, 9.6, 11.4, 10.2, 9.6, 10.4, 10.3, 10.1)
  pedigree <- data.frame(
    id = id,
    sire = rep(c(NA_character_, "1", "3"), each = 4),
    dam = rep(c(NA_character_, "2", "4"), each = 4)
  )
  A <- diag(12)
  if (unrelated) {
    pedigree$sire <- pedigree$dam <- rep(NA_character_, 12)
  } else {
    # Parents and full siblings share half their additive variance.
    for (sire in c(1, 3)) {
      parents <- sire + 0:1
      offspring <- which(pedigree$sire == as.character(sire))
      A[offspring, parents] <- A[parents, offspring] <- 0.5
      A[offspring, offspring] <- 0.5 + 0.5 * diag(4)
    }
  }
  list(
    formula = y ~ sex + animal(1 | id, pedigree = pedigree),
    data = data.frame(id, sex, y),
    pedigree = pedigree, A = A, y = y,
    X = cbind("(Intercept)" = 1, sexM = as.numeric(sex == "M"))
  )
}

# Diagonalise A on the residual subspace once for all bootstrap refits.
# For K orthonormal and K'X = 0, |H| |X'H^-1 X| = |X'X| |K'HK|.
hs_h2_design <- function(X, A) {
  X <- as.matrix(X)
  A <- as.matrix(A)
  n <- nrow(X)
  p <- ncol(X)
  if (!is.numeric(X) || !all(is.finite(X)) || !p || p >= n) {
    stop("X must be finite with positive residual degrees of freedom.")
  }
  Q <- qr(X)
  if (Q$rank != p) {
    stop("X must have full column rank and positive residual degrees of freedom.")
  }
  if (!is.numeric(A) || !all(dim(A) == n) || !all(is.finite(A)) ||
      !isSymmetric(A, check.attributes = FALSE)) {
    stop("A must be a finite symmetric relationship matrix in record order.")
  }
  tol <- 32 * n * .Machine$double.eps * max(1, norm(A, "I"))
  amin <- min(eigen(A, symmetric = TRUE, only.values = TRUE)$values)
  if (amin < -tol) stop("A must be positive semidefinite.")
  K <- qr.Q(Q, complete = TRUE)[, (p + 1):n, drop = FALSE]
  eig <- eigen(crossprod(K, A %*% K), symmetric = TRUE)
  list(
    X = X, A = A, K = K %*% eig$vectors, lambda = pmax(0, eig$values),
    logdet = 2 * sum(log(abs(diag(qr.R(Q))))),
    singular = amin <= tol, unidentified = diff(range(eig$values)) <= tol
  )
}

hs_h2_check_grid <- function(grid) {
  if (!is.numeric(grid) || !length(grid) || any(!is.finite(grid)) ||
      any(grid < 0 | grid > 1) || is.unsorted(grid, strictly = TRUE)) {
    stop("Supply strictly increasing h2 candidates in [0, 1].")
  }
}

# Return a scalar likelihood evaluator for this response. The residual
# contrasts also detect zero variance when y is a nonconstant vector in col(X).
hs_h2_response <- function(d, y) {
  if (!is.numeric(y) || length(y) != nrow(d$X)) {
    stop("The length of numeric y must match the number of rows in X.")
  }
  z <- drop(crossprod(d$K, as.numeric(y)))
  df <- length(z)
  status <- if (any(!is.finite(y))) {
    "nonfinite_response"
  } else if (max(abs(z)) <= 16 * length(y) * .Machine$double.eps * max(abs(y))) {
    "zero_total_variance"
  } else if (!is.finite(sum(z^2)) || sum(z^2) == 0) {
    "numerical_failure"
  } else if (d$unidentified) {
    "unidentified_ratio"
  } else {
    "ok"
  }
  loglik <- function(h) {
    v <- (1 - h) + h * d$lambda
    total <- mean(z^2 / v)
    -0.5 * (d$logdet + sum(log(v)) + df * (1 + log(2 * pi) + log(total)))
  }
  list(status = status, y = y, z = z, loglik = loglik)
}

# Refine local peaks separately, including peaks close to either endpoint.
# Compare exact endpoint values too. A singular upper face cannot be a fit.
hs_h2_maximum <- function(d, response) {
  grid <- (0:32) / 32
  last <- length(grid)
  if (d$singular) grid[last] <- 1 - .Machine$double.eps
  ll <- vapply(grid, response$loglik, numeric(1))
  peaks <- which(ll >= c(-Inf, ll[-last]) & ll >= c(ll[-1], -Inf))
  for (i in peaks) {
    bracket <- grid[c(max(1, i - 1), min(last, i + 1))]
    opt <- stats::optimize(response$loglik, bracket, maximum = TRUE, tol = 1e-10)
    if (opt$objective > ll[i]) grid[i] <- opt$maximum
    ll[i] <- max(ll[i], opt$objective)
  }
  best <- grid[which.max(ll)]
  if (d$singular && best == 1 - .Machine$double.eps) return(1)
  best
}

hs_h2_point <- function(d, response, h = NULL, parameters = FALSE) {
  status <- response$status
  if (is.null(h)) {
    h <- if (status == "ok") hs_h2_maximum(d, response) else NA_real_
  }
  if (isTRUE(h == 1) && d$singular) status <- "singular_covariance"
  ll <- if (status == "ok") response$loglik(h) else NA_real_
  if (status == "ok" && !is.finite(ll)) status <- "numerical_failure"
  out <- list(status = status, h2 = h, loglik = ll)
  if (!parameters || status != "ok") return(out)

  v <- (1 - h) + h * d$lambda
  total <- mean(response$z^2 / v)
  H <- h * d$A + (1 - h) * diag(nrow(d$A))
  # The residual is H K (K'HK)^-1 K'y. Recover GLS beta from X beta.
  residual <- H %*% (d$K %*% (response$z / v))
  beta <- as.numeric(qr.solve(d$X, response$y - residual))
  c(out, list(beta = beta, total = total, va = h * total, ve = (1 - h) * total))
}

# Supply a candidate to constrain h2, or omit it for the unrestricted fit.
hs_pedigree_h2_profile <- function(y, X, A, h2 = NULL) {
  if (!is.null(h2)) {
    if (length(h2) != 1L) stop("Supply one h2 candidate.")
    hs_h2_check_grid(h2)
  }
  d <- hs_h2_design(X, A)
  hs_h2_point(d, hs_h2_response(d, y), h2, parameters = TRUE)
}

# In the contrast basis, average information for (VA, VE) is a weighted
# cross-product of the two eigenvalue vectors. Propagate to h2 then logit(h2).
hs_h2_wald <- function(d, response, fit, level) {
  unavailable <- function(status) {
    list(status = status, lower = NA_real_, upper = NA_real_, se = NA_real_)
  }
  if (fit$status != "ok") return(unavailable(fit$status))
  h <- fit$h2
  if (h == 0 || h == 1) return(unavailable("boundary"))
  variance <- fit$va * d$lambda + fit$ve
  D <- cbind(d$lambda, 1) * (response$z / variance^(3 / 2))
  info <- crossprod(D) / 2
  if (!all(is.finite(info)) || rcond(info) <= .Machine$double.eps) {
    return(unavailable("singular_information"))
  }
  gradient <- c(1 - h, -h) / fit$total
  se <- sqrt(sum(gradient * solve(info, gradient)))
  margin <- stats::qnorm((1 + level) / 2) * se / (h * (1 - h))
  ci <- stats::plogis(stats::qlogis(h) + c(-margin, margin))
  list(status = "ok", lower = ci[1], upper = ci[2], se = se)
}

hs_h2_lr <- function(null, fit) {
  if (null$status != "ok" || fit$status != "ok") return(NA_real_)
  lr <- 2 * (fit$loglik - null$loglik)
  if (lr < -1e-8) return(NA_real_)
  max(0, lr)
}

hs_h2_tail <- function(observed, statistics, alpha) {
  B <- length(statistics)
  if (!B || !is.finite(observed) || observed < 0 || !(alpha > 0 && alpha < 1)) {
    stop("Need an observed likelihood ratio, refits and alpha in (0, 1).")
  }
  valid <- is.finite(statistics)
  failures <- sum(!valid)
  exceedances <- sum(valid & statistics >= observed - 1e-8)
  lower <- (1 + exceedances) / (B + 1)
  upper <- (1 + exceedances + failures) / (B + 1)
  # Avoid flipping equality when alpha was computed as 1 - level.
  threshold <- alpha + 2 * .Machine$double.eps
  decision <- if (upper <= threshold) {
    "reject"
  } else if (lower > threshold) {
    "accept"
  } else {
    "unresolved"
  }
  list(
    B = B, failures = failures, exceedances = exceedances,
    p_lower = lower, p_upper = upper, p_value = if (failures) NA_real_ else lower,
    decision = decision
  )
}

# Runs refer only to the supplied grid. Never interpolate across a failure.
hs_h2_invert <- function(grid, decisions) {
  hs_h2_check_grid(grid)
  if (length(decisions) != length(grid) ||
      !all(decisions %in% c("accept", "reject", "unresolved"))) {
    stop("Supply one accept, reject or unresolved decision per candidate.")
  }
  runs <- rle(decisions)
  end <- cumsum(runs$lengths)
  start <- end - runs$lengths + 1L
  intervals <- function(state) {
    keep <- runs$values == state
    data.frame(lower = grid[start[keep]], upper = grid[end[keep]])
  }
  components <- intervals("accept")
  unresolved <- intervals("unresolved")
  list(
    status = if (nrow(unresolved)) "unresolved" else "ok",
    grid = grid, decisions = decisions, components = components,
    unresolved = unresolved, total_length = sum(components$upper - components$lower)
  )
}

hs_h2_draws <- function(d, point, Z) {
  H <- point$h2 * d$A + (1 - point$h2) * diag(nrow(d$A))
  drop(d$X %*% point$beta) + sqrt(point$total) * t(chol(H)) %*% Z
}

hs_h2_percentile <- function(d, Y, alpha) {
  fits <- lapply(seq_len(ncol(Y)), function(i) {
    hs_h2_point(d, hs_h2_response(d, Y[, i]))
  })
  statuses <- vapply(fits, `[[`, "", "status")
  estimates <- vapply(fits, `[[`, numeric(1), "h2")
  failures <- sum(statuses != "ok")
  ci <- if (failures) {
    c(NA_real_, NA_real_)
  } else {
    stats::quantile(estimates, c(alpha / 2, 1 - alpha / 2), names = FALSE, type = 7)
  }
  list(
    status = if (failures) "failed_refits" else "ok", failures = failures,
    estimates = estimates, statuses = statuses, lower = ci[1], upper = ci[2],
    Y_boot = Y
  )
}

# Keep each attempted column in order, including failures. No replacement
# draws or retries. A larger constrained likelihood signals a failed search.
hs_h2_bootstrap <- function(d, null, fit, Y, alpha) {
  observed <- hs_h2_lr(null, fit)
  if (!is.finite(observed)) {
    return(list(
      status = if (null$status != "ok") null$status else "nesting_failure",
      null = null, observed = observed, decision = "unresolved", B = 0L,
      failures = 0L, p_lower = 0, p_upper = 1, p_value = NA_real_
    ))
  }
  rows <- lapply(seq_len(ncol(Y)), function(i) {
    r <- hs_h2_response(d, Y[, i])
    fixed <- hs_h2_point(d, r, null$h2)
    full <- hs_h2_point(d, r)
    statistic <- hs_h2_lr(fixed, full)
    status <- if (fixed$status != "ok") fixed$status else full$status
    if (status == "ok" && !is.finite(statistic)) status <- "nesting_failure"
    data.frame(
      null_loglik = fixed$loglik, full_loglik = full$loglik, h2 = full$h2,
      null_status = fixed$status, full_status = full$status, status = status,
      retries = 0L, statistic = statistic
    )
  })
  refits <- do.call(rbind, rows)
  c(
    list(status = "ok", null = null, observed = observed, Y_boot = Y, refits = refits),
    hs_h2_tail(observed, refits$statistic, alpha)
  )
}

# Internal comparison. Set the R seed before calling with B, or supply an
# n x B matrix Z of standard normals. To replay across languages, supply the
# actual response matrices Y_fitted and Y_null (one per candidate in order).
hs_pedigree_h2_intervals <- function(
  y, X, A, grid = (0:20) / 20, level = 0.95,
  B = NULL, Z = NULL, Y_fitted = NULL, Y_null = NULL
) {
  hs_h2_check_grid(grid)
  if (length(level) != 1L || !is.numeric(level) || !is.finite(level) ||
      level <= 0 || level >= 1) stop("level must lie in (0, 1).")
  d <- hs_h2_design(X, A)
  r <- hs_h2_response(d, y)
  fit <- hs_h2_point(d, r, parameters = TRUE)
  wald <- hs_h2_wald(d, r, fit, level)
  if (fit$status != "ok") {
    missing_set <- hs_h2_invert(grid, rep("unresolved", length(grid)))
    return(list(
      status = fit$status, fit = fit, level = level, wald = wald,
      profile = missing_set, calibrated = missing_set,
      percentile = list(status = fit$status, lower = NA_real_, upper = NA_real_)
    ))
  }

  alpha <- 1 - level
  nulls <- lapply(grid, function(h) hs_h2_point(d, r, h, parameters = TRUE))
  lr <- vapply(nulls, hs_h2_lr, numeric(1), fit = fit)
  # The point mass of 1/2 at zero applies only to the two exact endpoints.
  probs <- ifelse(grid %in% c(0, 1), max(0, 2 * level - 1), level)
  cutoff <- stats::qchisq(probs, df = 1)
  decisions <- ifelse(is.na(lr), "unresolved", ifelse(lr <= cutoff, "accept", "reject"))
  profile <- c(hs_h2_invert(grid, decisions), list(statistic = lr, cutoff = cutoff))

  n <- length(y)
  check_matrix <- function(M, draws = NULL) {
    if (!is.matrix(M) || !is.numeric(M) || nrow(M) != n || ncol(M) < 1 ||
        (!is.null(draws) && ncol(M) != draws)) {
      stop("Expected an n x B numeric matrix with one row per animal.")
    }
  }
  replay <- !is.null(Y_fitted) || !is.null(Y_null)
  if (replay) {
    if (!is.null(Z) || !is.null(B) || !is.list(Y_null) || length(Y_null) != length(grid)) {
      stop("Supply Y_fitted and one Y_null matrix per candidate without B or Z.")
    }
    check_matrix(Y_fitted)
  } else {
    if (is.null(Z)) {
      if (!is.numeric(B) || length(B) != 1L || !is.finite(B) || B < 1 || B != floor(B)) {
        stop("Supply a positive integer B, standard normals Z or response matrices.")
      }
      Z <- matrix(stats::rnorm(n * B), nrow = n)
    } else if (!is.null(B)) {
      stop("Supply only one of B and Z.")
    }
    check_matrix(Z)
    if (!all(is.finite(Z))) stop("Z must be finite.")
    Y_fitted <- hs_h2_draws(d, fit, Z)
  }
  percentile <- hs_h2_percentile(d, Y_fitted, alpha)
  tests <- lapply(seq_along(grid), function(i) {
    null <- nulls[[i]]
    Y <- NULL
    if (null$status == "ok") {
      Y <- if (replay) Y_null[[i]] else hs_h2_draws(d, null, Z)
      check_matrix(Y, ncol(Y_fitted))
    }
    hs_h2_bootstrap(d, null, fit, Y, alpha)
  })
  calibrated <- hs_h2_invert(grid, vapply(tests, `[[`, "", "decision"))
  calibrated$tests <- tests
  methods <- list(wald = wald, profile = profile, percentile = percentile, calibrated = calibrated)
  ok <- all(vapply(methods, `[[`, "", "status") == "ok")
  c(list(status = if (ok) "ok" else "partial", fit = fit, level = level), methods)
}
