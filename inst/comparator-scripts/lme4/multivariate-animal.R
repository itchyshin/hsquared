# Independent REML comparator for the complete two-trait fixtures in #10.
# Run from the repository root with
#   Rscript inst/comparator-scripts/lme4/multivariate-animal.R
# The optimizer receives no Julia estimates. Only the fitting step needs lme4.

# Tabular numerator relationship matrix, including inbred animals. Work in
# parent-first order but return both axes in the caller's pedigree order.
mv_pedigree_matrix <- function(ped) {
  ids <- as.character(ped$id)
  if (!length(ids) || anyNA(ids) || any(ids %in% c("", "0")) ||
      anyDuplicated(ids) || !all(c("sire", "dam") %in% names(ped))) {
    stop("Expected unique pedigree IDs, sire and dam columns.")
  }
  parents <- lapply(ped[c("sire", "dam")], function(x) {
    x <- as.character(x)
    x[x == "0" | x == ""] <- NA_character_
    if (any(!is.na(x) & !x %in% ids)) {
      stop("Unknown parent in pedigree.")
    }
    match(x, ids, nomatch = 0L)
  })
  A <- matrix(0, length(ids), length(ids), dimnames = list(ids, ids))
  done <- integer()
  while (length(done) < length(ids)) {
    known <- c(0L, done)
    ready <- which(parents$sire %in% known & parents$dam %in% known)
    ready <- setdiff(ready, done)
    if (!length(ready)) stop("Parent cycle in pedigree.")
    for (i in ready) {
      pair <- c(parents$sire[i], parents$dam[i])
      A[i, done] <- A[done, i] <- colSums(A[pair, done, drop = FALSE]) / 2
      A[i, i] <- 1 + if (all(pair > 0L)) A[pair[1], pair[2]] / 2 else 0
      done <- c(done, i)
    }
  }
  A
}

# Y has one row per record. Both traits have the same fixed design X but
# separate coefficients. Each animal must be observed in these small fixtures.
mv_lme4_reml <- function(ped, id, Y, X, permanent = FALSE) {
  traits <- colnames(Y)
  if (!is.matrix(Y) || ncol(Y) != 2L || is.null(traits) || anyNA(traits) ||
      any(!nzchar(traits)) || anyDuplicated(traits)) {
    stop("Expected two distinctly named traits.")
  }
  if (!is.matrix(X) || nrow(X) != nrow(Y) || length(id) != nrow(Y) ||
      !is.numeric(Y) || !is.numeric(X) || any(!is.finite(c(X, Y)))) {
    stop("Expected aligned record IDs and finite numeric Y and X matrices.")
  }
  if (!ncol(X) || ncol(X) >= nrow(X) || qr(X)$rank != ncol(X)) {
    stop("X must have full column rank and residual degrees of freedom.")
  }
  A <- mv_pedigree_matrix(ped)
  ids <- rownames(A)
  id <- as.character(id)
  if (!setequal(ids, id)) stop("Observed IDs must match the pedigree.")
  # REML can separate the components only if their covariance kernels
  # are linearly independent on the residual contrasts.
  Q <- qr.Q(qr(X), complete = TRUE)[, -seq_len(ncol(X)), drop = FALSE]
  kernels <- list(A[id, id], diag(nrow(Y)))
  if (permanent) kernels[[3]] <- outer(id, id, "==") * 1
  contrasts <- vapply(kernels, function(K) {
    as.vector(crossprod(Q, K %*% Q))
  }, numeric(ncol(Q)^2))
  sizes <- vapply(kernels, norm, numeric(1), type = "F")
  if (any(sqrt(colSums(contrasts^2)) <= 1e-12 * sizes) ||
      qr(contrasts)$rank != length(kernels)) {
    stop("Covariance components are not identifiable for this design.")
  }

  # Stack the two measurements within each record. Replace lme4's iid
  # animal design Z with Z L, where L L' = A. The permanent effect retains
  # the original incidence matrix, independent of pedigree relatedness.
  animal <- factor(rep(id, each = 2L), levels = ids)
  dat <- data.frame(
    y = as.vector(t(Y)), trait = factor(rep(traits, nrow(Y)), levels = traits),
    animal = animal, pe = animal
  )
  form <- y ~ 0 + trait + (0 + trait | animal)
  if (permanent) form <- stats::update(form, . ~ . + (0 + trait | pe))
  model <- lme4::lFormula(form, data = dat, REML = TRUE)
  re <- model$reTrms
  L <- t(chol(A))
  term <- match("animal", names(re$cnms))
  block <- seq.int(re$Gp[term] + 1L, re$Gp[term + 1L])
  re$Zt[block, ] <- kronecker(t(L[id, , drop = FALSE]), diag(2))
  dev <- lme4::mkLmerDevfun(model$fr, kronecker(X, diag(2)), re, REML = TRUE)
  env <- environment(dev)

  # W is lower triangular with determinant one. Whitening Y by W leaves
  # both the response and fixed-effect volume unchanged. lme4 profiles
  # sigma^2, so R0 = sigma^2 W^-1 W^-T spans the full residual covariance.
  # G0 and (optionally) P0 are unstructured on the whitened scale.
  whiten <- function(par) {
    matrix(c(exp(par[1]), par[2], 0, exp(-par[1])), 2L)
  }
  objective <- function(par) {
    env$resp$setResp(as.vector(whiten(par) %*% t(Y)))
    dev(par[-(1:2)])
  }
  # Use absolute stopping criteria even at a singular permanent covariance.
  # The default relative parameter tolerance can stop too far from the optimum.
  opt <- lme4::nloptwrap(
    c(0, 0, re$theta), objective, lower = c(-Inf, -Inf, re$lower),
    upper = rep(Inf, 2L + length(re$theta)),
    control = list(
      xtol_rel = 0, ftol_rel = 0, xtol_abs = 1e-9, ftol_abs = 1e-12,
      maxeval = 5000L
    )
  )
  if (opt$conv != 0L || !is.finite(opt$fval)) {
    stop("lme4 REML optimization failed: ", opt$message)
  }
  # Re-evaluate at the optimum to reset lme4's mutable response and predictor.
  best <- list(
    par = opt$par[-(1:2)], fval = objective(opt$par), conv = opt$conv
  )
  mod <- lme4::mkMerMod(env, best, re, model$fr)
  D <- solve(whiten(opt$par))
  rownames(D) <- traits
  vc <- lme4::VarCorr(mod)
  u <- lme4::ranef(mod, condVar = FALSE)
  G0 <- D %*% vc$animal %*% t(D)
  P0 <- if (permanent) D %*% vc$pe %*% t(D)
  R0 <- stats::sigma(mod)^2 * tcrossprod(D)
  between <- if (permanent) G0 + P0 else G0
  total <- diag(between + R0)
  beta <- matrix(lme4::fixef(mod), ncol = 2L, byrow = TRUE) %*% t(D)
  rownames(beta) <- colnames(X)
  list(
    G0 = G0, P0 = P0, R0 = R0, beta = beta,
    ebv = L %*% as.matrix(u$animal[ids, , drop = FALSE]) %*% t(D),
    pe = if (permanent) as.matrix(u$pe[ids, , drop = FALSE]) %*% t(D),
    h2 = diag(G0) / total,
    repeatability = if (permanent) diag(between) / total,
    loglik = as.numeric(stats::logLik(mod)), converged = TRUE,
    singular = lme4::isSingular(mod), evaluations = opt$feval,
    message = opt$message, version = as.character(utils::packageVersion("lme4"))
  )
}

mv_lme4_compare <- function(observed, reference, permanent = FALSE) {
  if (!isTRUE(reference$converged)) stop("Comparator did not converge.")
  fields <- c("G0", "R0", "h2", "beta", "ebv", "loglik")
  if (permanent) fields <- c(fields, "P0", "repeatability", "pe")
  vapply(fields, function(field) {
    x <- observed[[field]]
    y <- reference[[field]]
    if (!is.numeric(x) || !is.numeric(y) || !length(x) || length(x) != length(y) ||
        !identical(dim(x), dim(y)) || !identical(dimnames(x), dimnames(y)) ||
        !identical(names(x), names(y)) || any(!is.finite(c(x, y)))) {
      stop("Incompatible ", field, " estimates or labels.")
    }
    delta <- max(abs(x - y))
    limit <- if (field == "loglik") 1e-6 else 1e-4
    if (delta >= limit) {
      stop(field, " differs from lme4 by ", signif(delta, 6), " (limit ", limit, ").")
    }
    delta
  }, numeric(1))
}

mv_lme4_fixture <- function(path) {
  read_csv <- function(name) {
    utils::read.csv(file.path(path, paste0(name, ".csv")), stringsAsFactors = FALSE)
  }
  target <- function(name) {
    d <- read_csv(paste0("expected_", name))
    m <- as.matrix(d[-1])
    rownames(m) <- d[[1]]
    m
  }
  ped <- read_csv("pedigree")
  names(ped)[names(ped) == "animal"] <- "id"
  d <- read_csv("phenotypes")
  fit <- mv_lme4_reml(
    ped, d$animal, as.matrix(d[c("trait1", "trait2")]), cbind(Intercept = 1, x = d$x)
  )
  meta <- read_csv("expected_metadata")
  if (!identical(meta$value[meta$key == "converged"], "true")) {
    stop("The Julia target must have converged.")
  }
  observed <- list(
    G0 = target("genetic_covariance"), R0 = target("residual_covariance"),
    h2 = target("heritability")[, "h2"], beta = target("beta"), ebv = target("ebv"),
    loglik = as.numeric(meta$value[meta$key == "loglik"])
  )
  list(fit = fit, differences = mv_lme4_compare(observed, fit))
}

if (sys.nframe() == 0L) {
  path <- file.path("tests", "testthat", "fixtures", "phase4_multitrait_parity")
  cat(R.version.string, R.version$platform, "\n")
  print(tools::md5sum(file.path(path, c("pedigree.csv", "phenotypes.csv"))))
  cat("Two-trait REML with separate intercepts and x slopes, full G0 and R0.\n")
  cat("All records required. Absolute limits are 1e-4 and 1e-6 for log likelihood.\n")
  run <- mv_lme4_fixture(path)
  print(run$fit, digits = 10)
  cat("Maximum absolute differences from the stored Julia fit\n")
  print(run$differences)
}
