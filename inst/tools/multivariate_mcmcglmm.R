# Small, dense checks for the two-trait phase4_multitrait_parity fixture.
# Keep these independent of the R bridge, Julia and the optional MCMC packages.
mv_keys <- function(actual, expected, what) {
  if (is.null(actual) || anyNA(actual) || any(!nzchar(actual)) ||
      anyDuplicated(actual) || !setequal(actual, expected)) {
    stop("Missing, duplicate or unexpected ", what, " labels.", call. = FALSE)
  }
}

mv_finite <- function(x, what) {
  if (!is.numeric(x) || !all(is.finite(x))) {
    stop(what, " must be finite and numeric.", call. = FALSE)
  }
}

mv_chol <- function(x, what) {
  mv_finite(x, what)
  if (any(diag(x) <= 0)) stop(what, " must have positive diagonal entries.")
  if (!isSymmetric(unname(cov2cor(x)), tol = 1e-12)) {
    stop(what, " must be symmetric.", call. = FALSE)
  }
  tryCatch(chol(x), error = function(e) {
    stop(what, " must be positive definite.", call. = FALSE)
  })
}

mv_h2 <- function(genetic, residual) {
  # Scale before adding so that two finite variances cannot overflow.
  scale <- pmax(genetic, residual)
  g <- genetic / scale
  g / (g + residual / scale)
}

mv_read_agreement <- function(path) {
  traits <- c("trait1", "trait2")
  read <- function(file, cols) {
    keys <- intersect(cols, c("record", "animal", "sire", "dam"))
    types <- setNames(rep("character", length(keys)), keys)
    d <- read.csv(
      file.path(path, paste0(file, ".csv")), check.names = FALSE,
      stringsAsFactors = FALSE, colClasses = if (length(keys)) types else NA
    )
    mv_keys(names(d), cols, file)
    d[, cols, drop = FALSE]
  }
  target <- function(file, key, rows, cols = traits) {
    d <- read(paste0("expected_", file), c(key, cols))
    mv_keys(d[[key]], rows, file)
    mat <- as.matrix(d[match(rows, d[[key]]), cols, drop = FALSE])
    rownames(mat) <- rows
    mv_finite(mat, file)
    mat
  }

  ped <- read("pedigree", c("animal", "sire", "dam"))
  ids <- ped$animal
  mv_keys(ids, ids, "pedigree animal")
  for (parent in c("sire", "dam")) {
    id <- ped[[parent]]
    id[id == "0"] <- NA
    if (any(!is.na(id) & !id %in% ids)) stop("Unknown pedigree parent.")
    ped[[parent]] <- id
  }
  ped[] <- lapply(ped, factor)
  phe <- read("phenotypes", c("record", "animal", "x", traits))
  mv_keys(phe$record, phe$record, "record")
  if (!all(phe$animal %in% ids)) stop("Unknown phenotype animal.")
  phe$animal <- factor(phe$animal, levels = ids)
  mv_finite(as.matrix(phe[, c("x", traits)]), "phenotypes")

  G0 <- target("genetic_covariance", "trait", traits)
  R0 <- target("residual_covariance", "trait", traits)
  mv_chol(G0, "G0")
  mv_chol(R0, "R0")
  h2 <- target("heritability", "trait", traits, "h2")[, 1]
  if (max(abs(h2 - mv_h2(diag(G0), diag(R0)))) > 1e-12) {
    stop("Stored h2 disagrees with the covariance matrices.")
  }
  meta <- read("expected_metadata", c("key", "value"))
  required <- c("converged", "loglik", "genetic_correlation_trait1_trait2",
                "residual_correlation_trait1_trait2")
  mv_keys(meta$key, union(meta$key, required), "metadata")
  m <- setNames(meta$value, meta$key)
  if (!identical(m[["converged"]], "true")) stop("Julia target did not converge.")
  loglik <- as.numeric(m[["loglik"]])
  cors <- c(cor_G = as.numeric(m[["genetic_correlation_trait1_trait2"]]),
            cor_R = as.numeric(m[["residual_correlation_trait1_trait2"]]))
  mv_finite(c(loglik, cors), "Julia metadata")
  if (max(abs(cors - c(cov2cor(G0)[1, 2], cov2cor(R0)[1, 2]))) > 1e-12) {
    stop("Stored correlations disagree with the covariance matrices.")
  }
  list(ped = ped, phe = phe, G0 = G0, R0 = R0, h2 = h2, cors = cors,
       beta = target("beta", "effect", c("Intercept", "x")),
       ebv = target("ebv", "animal", ids), loglik = loglik)
}

# Test the Julia REML target using the precision from MCMCglmm's pedigree.
# Stack records within traits. Integrate the fixed effects with a flat prior.
# The inverse mixed-model matrix then includes fixed-effect uncertainty.
mv_check_reml <- function(ref, Ainv) {
  ids <- rownames(ref$ebv)
  Q <- as.matrix(Ainv)
  mv_keys(rownames(Q), ids, "animal row")
  # inverseA() names only the rows, with the same animal order on both axes.
  if (is.null(colnames(Q))) colnames(Q) <- rownames(Q)
  mv_keys(colnames(Q), ids, "animal column")
  Q <- Q[ids, ids]
  Uq <- mv_chol(Q, "animal precision")
  Ug <- mv_chol(ref$G0, "G0")
  Ur <- mv_chol(ref$R0, "R0")
  n <- nrow(ref$phe)
  q <- length(ids)
  y <- as.vector(as.matrix(ref$phe[, colnames(ref$G0)]))
  X <- cbind(1, ref$phe$x)
  Z <- diag(q)[match(ref$phe$animal, ids), , drop = FALSE]
  D <- cbind(kronecker(diag(2), X), kronecker(diag(2), Z))
  W <- kronecker(chol2inv(Ur), diag(n))
  Kinv <- kronecker(chol2inv(Ug), Q)
  p <- 2 * ncol(X)
  random <- p + seq_len(2 * q)
  C <- crossprod(D, W %*% D)
  C[random, random] <- C[random, random] + Kinv
  Uc <- chol(C)
  V <- chol2inv(Uc)
  rhs <- crossprod(D, W %*% y)
  b <- backsolve(Uc, forwardsolve(t(Uc), rhs))
  u <- matrix(b[random], q)
  e <- matrix(y - D %*% b, n)

  # Restricted likelihood via the determinant identity for the augmented
  # system. Evaluate the quadratic from residuals to avoid cancellation.
  ld <- function(U) 2 * sum(log(diag(U)))
  quadratic <- function(x, precision) {
    v <- as.vector(x)
    drop(crossprod(v, precision %*% v))
  }
  loglik <- -0.5 * (
    (2 * n - p) * log(2 * pi) + n * ld(Ur) + q * ld(Ug) - 2 * ld(Uq) +
      ld(Uc) + quadratic(e, W) + quadratic(u, Kinv)
  )

  # At an interior REML solution a single EM update returns G0 and R0.
  # Add the conditional covariance trace to each cross-product, including
  # off-diagonals. Checking BLUPs alone misses a common variance rescaling.
  u_var <- V[random, random]
  e_var <- D %*% V %*% t(D)
  G <- crossprod(u, Q %*% u)
  R <- crossprod(e)
  for (i in 1:2) {
    for (j in 1:2) {
      ui <- (i - 1) * q + seq_len(q)
      uj <- (j - 1) * q + seq_len(q)
      ei <- (i - 1) * n + seq_len(n)
      ej <- (j - 1) * n + seq_len(n)
      G[i, j] <- G[i, j] + sum(Q * u_var[ui, uj])
      R[i, j] <- R[i, j] + sum(e_var[cbind(ei, ej)])
    }
  }
  delta <- c(loglik = abs(loglik - ref$loglik),
             beta = max(abs(b[seq_len(p)] - ref$beta)),
             ebv = max(abs(u - ref$ebv)),
             G0 = max(abs(G / q - ref$G0)), R0 = max(abs(R / n - ref$R0)))
  # Conditional solutions use fixed covariance inputs. The EM check also
  # depends on the precision of the original numerical optimisation.
  tol <- c(loglik = 1e-8, beta = 1e-8, ebv = 1e-8, G0 = 1e-4, R0 = 1e-4)
  failed <- !is.finite(delta) | delta > tol[names(delta)]
  if (any(failed)) {
    stop("Julia REML target mismatch: ", paste(names(delta)[failed], collapse = ", "))
  }
  delta
}

# Map the MCMCglmm columns and the Julia fixture into the same trait order.
mv_posterior <- function(ref, fit) {
  vcv <- as.matrix(fit$VCV)
  sol <- as.matrix(fit$Sol)
  if (nrow(vcv) < 2L || nrow(vcv) != nrow(sol) ||
      !identical(attr(fit$VCV, "mcpar"), attr(fit$Sol, "mcpar"))) {
    stop("VCV and Sol need the same posterior draws.")
  }
  mv_finite(vcv, "VCV")
  mv_finite(sol, "Sol")
  traits <- colnames(ref$G0)
  prefix <- paste0("trait", traits)
  pairs <- as.vector(outer(prefix, prefix, paste, sep = ":"))
  g <- paste0(pairs, ".animal")
  r <- paste0(pairs, ".units")
  mv_keys(colnames(vcv), c(g, r), "VCV")
  G <- vcv[, g]
  R <- vcv[, r]
  correlation <- function(x) {
    if (any(x[, c(1, 4)] <= 0)) stop("Variances must be positive.")
    rho <- x[, 2:3] / sqrt(x[, 1]) / sqrt(x[, 4])
    if (any(abs(rho[, 1] - rho[, 2]) > 1e-12)) {
      stop("VCV draws must be symmetric.")
    }
    if (any(abs(rho) >= 1)) stop("VCV draws must be positive definite.")
    rho[, 1]
  }
  cors <- cbind(cor_G = correlation(G), cor_R = correlation(R))
  # Transform each draw BEFORE taking means or intervals.
  h2 <- mv_h2(G[, c(1, 4)], R[, c(1, 4)])
  beta <- as.vector(rbind(prefix, paste0(prefix, ":x")))
  ids <- rownames(ref$ebv)
  animals <- as.vector(outer(ids, prefix, function(id, tr) paste0(tr, ".animal.", id)))
  mv_keys(colnames(sol), c(beta, animals), "Sol")
  ebv <- matrix(colMeans(sol[, animals]), nrow(ref$ebv), dimnames = dimnames(ref$ebv))
  if (any(apply(cbind(ebv, ref$ebv), 2, sd) == 0)) stop("EBVs cannot be constant.")
  ebv_cor <- diag(cor(ebv, ref$ebv))

  cells <- c("11", "21", "12", "22")
  labels <- c(paste0("G0_", cells), paste0("R0_", cells),
              paste0("beta_", rep(traits, each = 2), "_", rownames(ref$beta)),
              paste0("h2_", traits), colnames(cors))
  draws <- cbind(G, R, sol[, beta], h2, cors)
  colnames(draws) <- labels
  target <- setNames(c(ref$G0, ref$R0, ref$beta, ref$h2, ref$cors), labels)
  list(draws = draws, target = target, mean = colMeans(draws),
       ebv = ebv, ebv_cor = ebv_cor)
}

mv_hpd_checks <- function(target, limits) {
  mv_keys(rownames(limits), names(target), "interval row")
  mv_keys(colnames(limits), c("lower", "upper"), "interval column")
  mv_finite(limits, "intervals")
  limits <- limits[names(target), c("lower", "upper")]
  if (any(limits[, 1] > limits[, 2])) stop("Reversed interval endpoints.")
  limits[, 1] <= target & target <= limits[, 2]
}
