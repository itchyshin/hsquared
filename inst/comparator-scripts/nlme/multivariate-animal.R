# Run from the repository root with
# Rscript inst/comparator-scripts/nlme/multivariate-animal.R
# Independent, dense, two-trait REML comparator for issue #10. It requires
# complete trait pairs but permits unequal visit counts and unmeasured parents.
# No hsquared code, Julia installation or target-based starting values required.

# Tabular numerator relationship recursion in the input animal order.
pedigree_matrix <- function(ped) {
  if (!all(c("animal", "sire", "dam") %in% names(ped))) {
    stop("Pedigree needs animal, sire and dam columns.")
  }
  ids <- as.character(ped$animal)
  if (!length(ids) || anyNA(ids) || any(ids %in% c("", "0")) || anyDuplicated(ids)) {
    stop("Pedigree animal IDs must be unique and non-missing.")
  }
  index <- function(x) {
    x <- as.character(x)
    missing <- is.na(x) | x %in% c("", "0")
    pos <- match(x, ids)
    if (anyNA(pos[!missing])) {
      stop("Pedigree contains an unknown parent ID.")
    }
    pos[missing] <- 0L
    pos
  }
  sire <- index(ped$sire)
  dam <- index(ped$dam)
  A <- matrix(0, length(ids), length(ids), dimnames = list(ids, ids))
  done <- integer()
  while (length(done) < length(ids)) {
    ready <- c(0L, done)
    todo <- setdiff(which(sire %in% ready & dam %in% ready), done)
    if (!length(todo)) {
      stop("Pedigree contains a cycle.")
    }
    for (i in todo) {
      # Index zero omits an unknown parent from the sum.
      parents <- c(sire[i], dam[i])
      A[i, done] <- colSums(A[parents, done, drop = FALSE]) / 2
      A[done, i] <- A[i, done]
      A[i, i] <- 1 + sum(A[sire[i], dam[i]]) / 2
      done <- c(done, i)
    }
  }
  A
}

fit_nlme <- function(ped, pheno) {
  traits <- c("trait1", "trait2")
  A <- pedigree_matrix(ped)
  idx <- match(as.character(pheno$animal), rownames(A))
  if (length(idx) != nrow(pheno) || anyNA(idx)) {
    stop("Every record must match a pedigree animal.")
  }
  Y <- as.matrix(pheno[traits])
  X <- cbind(1, pheno$x)
  n <- nrow(Y)
  if (!is.numeric(Y) || !is.numeric(X) || any(!is.finite(c(X, Y)))) {
    stop("Supply finite x and both traits for every record.")
  }
  if (n <= 2L || ncol(X) != 2L || qr(X)$rank != 2L) {
    stop("The intercept and x need full rank and residual degrees of freedom.")
  }
  # Keep the optimization invariant to trait units, then restore the output
  # scales, including the determinant on the n - rank(X) REML contrasts.
  units <- apply(Y, 2L, stats::sd)
  if (any(!is.finite(units)) || any(units == 0)) {
    stop("Both traits must have finite, positive sample variances.")
  }
  Y <- sweep(Y, 2, units, "/")

  # A = L L', Z L = U D V'. Rotate both traits and both fixed columns by
  # U'. Each independent record pair now has covariance d_i^2 G0 + R0.
  # Keep all n left vectors, including the pure-residual contrasts when
  # n exceeds the number of animals. Orthogonality preserves the REML logLik.
  L <- t(chol(A))
  ZL <- L[idx, , drop = FALSE]
  # REML sees only contrasts orthogonal to X. If their relationship
  # matrix is proportional to I, G0 and R0 cannot be separated.
  K <- tcrossprod(qr.qty(qr(X), ZL)[-(1:2), , drop = FALSE])
  scale <- mean(diag(K))
  diag(K) <- diag(K) - scale
  if (max(abs(K)) <= sqrt(.Machine$double.eps) * max(1, scale)) {
    stop("The animal and residual covariances are not identifiable after fitting X.")
  }
  s <- svd(ZL, nu = n)
  X <- crossprod(s$u, X)
  Y <- crossprod(s$u, Y)
  d <- c(s$d, numeric(n - length(s$d)))
  block <- rep(seq_len(n), each = 2L)
  first <- rep(c(1, 0), n)
  second <- 1 - first
  dat <- data.frame(
    y = as.vector(t(Y)), block = factor(block), trait = 1L + second,
    i1 = first * X[block, 1], x1 = first * X[block, 2],
    i2 = second * X[block, 1], x2 = second * X[block, 2],
    z1 = first * d[block], z2 = second * d[block]
  )
  fit <- nlme::lme(
    y ~ 0 + i1 + x1 + i2 + x2,
    random = ~ 0 + z1 + z2 | block,
    correlation = nlme::corSymm(form = ~ trait | block),
    weights = nlme::varIdent(form = ~ 1 | trait),
    data = dat, method = "REML",
    control = nlme::lmeControl(
      opt = "optim", optimMethod = "BFGS", msMaxIter = 300L,
      msTol = 1e-11, returnObject = FALSE
    )
  )
  covariance <- function(x) {
    matrix(x, 2, 2, dimnames = list(traits, traits)) * outer(units, units)
  }
  G <- covariance(nlme::getVarCov(fit))
  R <- covariance(nlme::getVarCov(fit, individual = "1", type = "conditional")[[1]])
  # The latent random coefficients are in V coordinates. Unobserved
  # directions have BLUP zero, including when there are more animals than rows.
  effects <- nlme::ranef(fit)
  rows <- match(as.character(seq_along(s$d)), rownames(effects))
  ebv <- L %*% s$v %*% as.matrix(effects[rows, c("z1", "z2")])
  colnames(ebv) <- traits
  beta <- matrix(nlme::fixef(fit), 2, 2, dimnames = list(c("Intercept", "x"), traits))
  list(
    method = fit$method, G0 = G, R0 = R,
    beta = sweep(beta, 2, units, "*"),
    h2 = diag(G) / (diag(G) + diag(R)), ebv = sweep(ebv, 2, units, "*"),
    rg = stats::cov2cor(G)[1, 2], re = stats::cov2cor(R)[1, 2],
    loglik = as.numeric(stats::logLik(fit)) - (n - ncol(X)) * sum(log(units))
  )
}

compare_phase4 <- function(path) {
  read <- function(name) utils::read.csv(file.path(path, paste0(name, ".csv")))
  fit <- fit_nlme(read("pedigree"), read("phenotypes"))
  # Read the targets only after the cold fit. Align every labelled axis
  # before subtracting, so neither recycling nor row order can mask a miss.
  target <- function(name, rows, cols) {
    x <- read(paste0("expected_", name))
    if (anyDuplicated(x[[1]]) || !setequal(x[[1]], rows) ||
        !setequal(names(x)[-1], cols)) {
      stop("Mismatched identifiers in expected_", name, ".csv")
    }
    as.matrix(x[match(rows, x[[1]]), cols, drop = FALSE])
  }
  meta <- read("expected_metadata")
  values <- stats::setNames(meta$value, meta$key)
  if (anyDuplicated(meta$key) || !identical(values[["converged"]], "true")) {
    stop("Expected a unique, converged Julia reference.")
  }
  traits <- colnames(fit$G0)
  delta <- c(
    G0 = max(abs(fit$G0 - target("genetic_covariance", traits, traits))),
    R0 = max(abs(fit$R0 - target("residual_covariance", traits, traits))),
    beta = max(abs(fit$beta - target("beta", rownames(fit$beta), traits))),
    h2 = max(abs(fit$h2 - target("heritability", traits, "h2")[, 1])),
    ebv = max(abs(fit$ebv - target("ebv", rownames(fit$ebv), traits))),
    rg = abs(fit$rg - as.numeric(values[["genetic_correlation_trait1_trait2"]])),
    re = abs(fit$re - as.numeric(values[["residual_correlation_trait1_trait2"]])),
    loglik = abs(fit$loglik - as.numeric(values[["loglik"]]))
  )
  list(fit = fit, delta = delta,
       pass = all(is.finite(delta)) && max(delta) < 8e-5 && delta[["loglik"]] < 1e-6)
}

if (sys.nframe() == 0L) {
  out <- compare_phase4("tests/testthat/fixtures/phase4_multitrait_parity")
  cat(R.version.string, "| nlme", as.character(utils::packageVersion("nlme")),
      "| REML BFGS converged (returnObject = FALSE)\n")
  print(out$fit, digits = 10)
  cat("Maximum absolute differences from HSquared.jl (8e-5, loglik 1e-6)\n")
  print(out$delta)
  if (!out$pass) stop("Phase 4 REML comparison failed.")
}
