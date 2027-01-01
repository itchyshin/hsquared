# Validation utilities for the two data-raw bivariate comparator studies.
# Match labels before doing any arithmetic. In particular, indexing one
# beta table by the other can silently drop a missing trait-by-effect pair.
mv_check <- function(ok, what, problem) {
  if (!isTRUE(ok)) stop(what, " ", problem, call. = FALSE)
}

mv_keys <- function(x, expected, what) {
  mv_check(is.character(x) && length(x) > 0L && !anyNA(x) && all(nzchar(x)) &&
    !anyDuplicated(x) && !anyDuplicated(expected) && setequal(x, expected),
    what, "has missing, duplicated or unexpected labels.")
}

mv_numeric <- function(x, what) {
  mv_check(is.numeric(x) && all(is.finite(x)), what, "must contain finite estimates.")
  x
}

mv_matrix <- function(x, rows, traits, what) {
  mv_check(is.matrix(x), what, "must be a matrix.")
  mv_keys(rownames(x), rows, what)
  mv_keys(colnames(x), traits, what)
  mv_numeric(x[rows, traits, drop = FALSE], what)
}

mv_cov <- function(x, traits, what) {
  x <- mv_matrix(x, traits, traits, what)
  mv_check(isSymmetric(x) && all(diag(x) > 0), what,
    "must be symmetric with positive marginal variances.")
  # Check in correlation units so changing the units of one trait cannot
  # hide a negative eigenvalue. A rank-one permanent block is admissible.
  rho <- abs(x[1L, 2L] / sqrt(x[1L, 1L]) / sqrt(x[2L, 2L]))
  mv_check(rho <= 1 + 1e-12, what, "is not positive semidefinite.")
  mv_check(what != "R0" || rho < 1 - 1e-12, what, "must be positive definite.")
  x
}

mv_long <- function(row, trait, value, rows, traits, what) {
  i <- match(row, rows)
  j <- match(trait, traits)
  n <- length(rows) * length(traits)
  mv_check(length(i) == n && length(j) == n && length(value) == n,
    what, "has an incomplete or oversized table.")
  k <- i + (j - 1L) * length(rows)
  mv_check(!anyNA(k) && !anyDuplicated(k), what, "needs one estimate for each label pair.")
  matrix(mv_numeric(value, what)[order(k)], ncol = length(traits),
    dimnames = list(rows, traits))
}

mv_phase4 <- function(path) {
  read <- function(name) {
    utils::read.csv(file.path(path, paste0(name, ".csv")), check.names = FALSE,
      stringsAsFactors = FALSE)
  }
  ped <- read("pedigree")
  names(ped)[names(ped) == "animal"] <- "id"
  for (key in c("sire", "dam")) ped[[key]][ped[[key]] == "0"] <- NA_character_
  mv_keys(ped$id, ped$id, "pedigree")
  data <- read("phenotypes")
  mv_keys(data$record, data$record, "record")
  mv_check(setequal(data$animal, ped$id), "phenotype", "IDs differ from pedigree.")
  traits <- c("trait1", "trait2")
  mv_numeric(as.matrix(data[c("x", traits)]), "phenotypes")
  wide <- function(name, rows) {
    d <- read(paste0("expected_", name))
    x <- as.matrix(d[-1L])
    rownames(x) <- d[[1L]]
    mv_matrix(x, rows, traits, name)
  }
  h <- read("expected_heritability")
  mv_keys(h$trait, traits, "h2")
  meta <- read("expected_metadata")
  mv_keys(meta$key, meta$key, "metadata")
  values <- stats::setNames(meta$value, meta$key)
  mv_check(identical(unname(values["converged"]), "true"), "Julia", "did not converge.")
  target <- list(
    G0 = mv_cov(wide("genetic_covariance", traits), traits, "G0"),
    R0 = mv_cov(wide("residual_covariance", traits), traits, "R0"),
    beta = wide("beta", c("Intercept", "x")),
    h2 = stats::setNames(mv_numeric(h$h2, "h2"), h$trait)[traits],
    ebv = wide("ebv", ped$id),
    loglik = mv_numeric(as.numeric(values["loglik"]), "loglik")
  )
  list(ped = ped, data = data, target = target)
}

mv_pe_target <- function(result, ids) {
  mv_check(identical(result$diagnostics[["target"]], "multivariate_repeatability_reml"),
    "Julia", "must use the multivariate repeatability estimator.")
  mv_check(isTRUE(result[["converged"]]), "Julia", "did not converge.")
  mv_check(length(result[["loglik"]]) == 1L, "loglik", "must be scalar.")
  traits <- c("y1", "y2")
  mv_keys(ids, ids, "animal")
  effects <- function(d, name) mv_long(d$id, d$trait, d$value, ids, traits, name)
  ratio <- function(d, name) {
    mv_keys(d$trait, traits, name)
    stats::setNames(mv_numeric(d$estimate, name), d$trait)[traits]
  }
  b <- result$fixed_effects
  list(
    G0 = mv_cov(result$genetic_covariance, traits, "G0"),
    P0 = mv_cov(result$permanent_covariance, traits, "P0"),
    R0 = mv_cov(result$residual_covariance, traits, "R0"),
    beta = mv_long(b$term, b$trait, b$estimate, "(Intercept)", traits, "beta"),
    h2 = ratio(result$heritability, "h2"),
    repeatability = ratio(result$repeatability, "repeatability"),
    ebv = effects(result$breeding_values, "ebv"),
    pe = effects(result$permanent_effects, "pe"),
    loglik = mv_numeric(result$loglik, "loglik")
  )
}

mv_sommer_estimates <- function(fit, target) {
  mv_check(isTRUE(fit[["convergence"]]), "sommer", "did not converge.")
  permanent <- !is.null(target$P0)
  terms <- c("u:animal", if (permanent) "u:pe")
  mv_keys(names(fit$sigma), c(terms, "u:units"), "sommer sigma")
  mv_keys(names(fit$U), terms, "sommer U")
  traits <- colnames(target$G0)
  ids <- rownames(target$ebv)
  effects <- function(term, what) {
    u <- fit$U[[term]]
    mv_keys(names(u), traits, what)
    out <- vapply(u[traits], function(v) {
      mv_keys(names(v), ids, what)
      mv_numeric(v[ids], what)
    }, numeric(length(ids)))
    rownames(out) <- ids
    out
  }
  G <- mv_cov(fit$sigma[["u:animal"]], traits, "G0")
  R <- mv_cov(fit$sigma[["u:units"]], traits, "R0")
  P <- if (permanent) mv_cov(fit$sigma[["u:pe"]], traits, "P0") else 0
  denom <- diag(G + P + R)
  b <- fit$Beta
  terms <- rownames(target$beta)
  effect <- as.character(b$Effect)
  if ("Intercept" %in% terms) effect[effect == "(Intercept)"] <- "Intercept"
  out <- list(
    G0 = G, R0 = R, h2 = diag(G) / denom,
    beta = mv_long(effect, b$Trait, b$Estimate, terms, traits, "beta"),
    ebv = effects("u:animal", "ebv")
  )
  if (permanent) {
    out$P0 <- P
    out$pe <- effects("u:pe", "pe")
    out$repeatability <- diag(G + P) / denom
  }
  out
}

# Absolute maxima implement docs/design/23-comparator-policy.md. The
# repeatability study uses the same precision as a regression check only.
# Only the R reference uses Julia's likelihood convention. Do not subtract
# the raw sommer monitor statistic from Julia's restricted log likelihood.
mv_compare <- function(target, observed) {
  keys <- c("G0", "R0", "beta", "h2", "ebv",
    if (!is.null(target$P0)) c("P0", "repeatability", "pe"))
  if (!is.null(observed$loglik)) keys <- c(keys, "loglik")
  mv_keys(names(observed), keys, "comparison")
  delta <- vapply(keys, function(key) {
    x <- mv_numeric(target[[key]], key)
    y <- mv_numeric(observed[[key]], key)
    if (is.matrix(x)) {
      y <- mv_matrix(y, rownames(x), colnames(x), key)
    } else if (key == "loglik") {
      mv_check(length(x) == 1L && length(y) == 1L, key, "must be scalar.")
    } else {
      mv_keys(names(y), names(x), key)
      y <- y[names(x)]
    }
    max(abs(x - y))
  }, numeric(1))
  limit <- ifelse(keys == "loglik", 1e-6, 1e-4)
  bad <- which(delta > limit)
  if (length(bad)) {
    stop("Maximum absolute differences exceed limits: ",
      paste(sprintf("%s %.8g > %g", keys[bad], delta[bad], limit[bad]), collapse = ", "),
      call. = FALSE)
  }
  delta
}
