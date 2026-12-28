#' G-matrix geometry and evolvability
#'
#' `r lifecycle::badge("experimental")`
#'
#' These extractors summarise the genetic variance-covariance matrix `G` of a
#' multivariate `hsquared_fit` (a `cbind()` response; dense and
#' validation-scale, capped by `max_dense_cells`) through its
#' **rotation-invariant** geometry, following Hansen & Houle (2008). They are
#' defined on `G` itself (not on factor loadings), so they are well defined for
#' any multivariate fit -- unstructured, diagonal, or (when bridged) low-rank /
#' factor-analytic -- and do not depend on a loading rotation convention.
#'
#' - `eigen_G()` returns the genetic eigenstructure: `values` (the variance along
#'   each genetic principal axis, descending) and `vectors` (the genetic
#'   principal components, sign-canonicalised so the largest-magnitude element of
#'   each is positive).
#' - `g_max()` returns the leading genetic axis: its `eigenvalue` and
#'   `eigenvector` (the direction of maximum evolvability).
#' - `mean_evolvability()` is the average evolvability over random selection
#'   directions, `tr(G) / t`.
#' - `evolvability(fit, direction)` is `e(beta) = beta'G beta` (unit `beta`): the additive
#'   genetic variance available to directional selection along `direction`.
#' - `variance_along_gradient(fit, direction, normalize)` is `beta'G beta` for a unit
#'   `direction` (`normalize = TRUE`, equal to `evolvability()`) or for the raw
#'   `direction` (`normalize = FALSE`).
#' - `respondability(fit, direction)` is `||G beta||`: the length of the response.
#' - `conditional_evolvability(fit, direction)` is `1 / (beta' G^-1 beta)`: evolvability
#'   when all other directions are held under stabilising selection (requires a
#'   positive-definite `G`).
#' - `autonomy(fit, direction)` is `conditional_evolvability / evolvability`
#'   in `(0, 1]` (requires a positive-definite `G`).
#'
#' The checks on `G` account for differences in trait units. A trait with
#' zero variance must have zero covariance with every other trait. The two
#' metrics that use the inverse of `G` also require the ratio of largest to
#' smallest eigenvalue to be at most `1 / sqrt(.Machine$double.eps)`, as in
#' HSquared.jl. Above this limit, rounding errors can dominate the result.
#'
#' These are computed in R from the fitted `genetic_covariance(fit)` and match
#' the engine's `evolvability.jl` definitions (verified by a skip-guarded live
#' parity test). They are descriptive geometry of the estimated `G`; they carry
#' the same experimental, REML-only, not-coverage-calibrated status as the
#' multivariate fit itself and report no standard errors.
#'
#' @param object An `hsquared_fit` from the multivariate model.
#' @param direction A numeric vector of selection gradients, one per trait.
#'   It is normalised to unit length unless `normalize = FALSE` in
#'   `variance_along_gradient()`.
#' @param ... Unused.
#'
#' @return A scalar for the directional metrics; a list for `eigen_G()`
#'   (`values`, `vectors`) and `g_max()` (`eigenvalue`, `eigenvector`).
#'
#' @references Hansen, T. F., & Houle, D. (2008). Measuring and comparing
#'   evolvability and constraint in multivariate characters. *Journal of
#'   Evolutionary Biology*, 21(5), 1201-1219.
#' @name g_matrix_geometry
NULL

# Mirror HSquared.jl's _check_symmetric_psd_G, including the check on the
# correlation scale when the traits have very different variances.
hs_fit_genetic_G <- function(object) {
  if (!inherits(object, "hsquared_fit")) {
    stop("`object` must be an `hsquared_fit` object.", call. = FALSE)
  }
  G <- object$result$genetic_covariance
  if (is.null(G)) {
    stop(
      "G-matrix geometry requires a multivariate fit that reports a ",
      "`genetic_covariance()` matrix -- a `cbind(trait1, trait2, ...)` response ",
      "with `animal(1 | id, pedigree = ped)`.",
      call. = FALSE
    )
  }
  G <- as.matrix(G)
  storage.mode(G) <- "double"
  if (nrow(G) != ncol(G)) {
    stop("The genetic covariance matrix must be square.", call. = FALSE)
  }
  if (!nrow(G)) {
    stop("The genetic covariance matrix must be nonempty.", call. = FALSE)
  }
  if (any(!is.finite(G))) {
    stop("The genetic covariance matrix must be finite.", call. = FALSE)
  }
  if (!identical(rownames(G), colnames(G))) {
    stop(
      "Genetic covariance rows and columns must match in trait order.",
      call. = FALSE
    )
  }
  scale <- max(abs(G))
  if (scale == 0) {
    return(G)
  }
  tol <- 1e-12
  scaled <- G / scale
  if (norm(scaled - t(scaled), "F") > tol * norm(scaled, "F")) {
    stop("The genetic covariance matrix must be symmetric.", call. = FALSE)
  }
  # Julia's Symmetric(G) uses the upper triangle. Keep the original rows
  # for the zero-variance check even if the asymmetry is within tolerance.
  S <- G
  S[lower.tri(G)] <- t(G)[lower.tri(G)]
  ev <- eigen(S, symmetric = TRUE, only.values = TRUE)$values
  if (any(!is.finite(ev))) {
    stop("Genetic covariance eigenvalues must be finite.", call. = FALSE)
  }
  d <- diag(G)
  if (min(ev) < -tol * scale || min(d) < -tol * scale) {
    stop(
      "The genetic covariance matrix must be positive semidefinite.",
      call. = FALSE
    )
  }
  for (i in which(d <= 0)) {
    if (any(G[i, -i] != 0)) {
      stop(
        "A trait with nonpositive variance must have zero covariance.",
        call. = FALSE
      )
    }
  }
  positive <- d > 0
  if (sum(positive) > 1L) {
    # Divide by each SD separately to avoid forming a product of variances.
    s <- sqrt(d[positive])
    R <- t(G[positive, positive, drop = FALSE] / s) / s
    if (
      any(!is.finite(R)) ||
        min(eigen(R, symmetric = TRUE, only.values = TRUE)$values) < -tol
    ) {
      stop(
        "The genetic covariance matrix must be positive semidefinite ",
        "after trait scaling.",
        call. = FALSE
      )
    }
  }
  S
}

hs_g_inverse_metric <- function(object, direction, metric) {
  G <- hs_fit_genetic_G(object)
  scale <- max(abs(G))
  scaled <- if (scale > 0) G / scale else G
  factor <- tryCatch(chol(scaled), error = function(e) NULL)
  if (is.null(factor)) {
    stop(
      "This metric requires a positive-definite genetic covariance matrix. ",
      "A singular G has no conditional evolvability or autonomy.",
      call. = FALSE
    )
  }
  ev <- eigen(scaled, symmetric = TRUE, only.values = TRUE)$values
  if (min(ev) <= 0 || max(ev) / min(ev) > 1 / sqrt(.Machine$double.eps)) {
    stop(
      "The genetic covariance matrix is too ill-conditioned for ",
      "conditional evolvability or autonomy.",
      call. = FALSE
    )
  }
  b <- hs_normalize_direction(direction, nrow(G))
  # For scaled = U' U, b' scaled^-1 b = ||U'^-1 b||^2. Keep the ratio
  # for autonomy entirely on this scale so the units cancel exactly.
  quadratic <- sum(backsolve(factor, b, transpose = TRUE)^2)
  value <- if (metric == "autonomy") {
    (1 / quadratic) / as.numeric(crossprod(b, scaled %*% b))
  } else {
    scale / quadratic
  }
  if (!is.finite(value) || value <= 0) {
    stop(metric, " is outside the positive finite range.", call. = FALSE)
  }
  if (metric == "autonomy") min(1, value) else value
}

hs_g_variance <- function(G, b) {
  value <- as.numeric(crossprod(b, G %*% b))
  if (!is.finite(value)) {
    stop("Genetic variance is outside the finite range.", call. = FALSE)
  }
  max(0, value)
}

hs_normalize_direction <- function(direction, t) {
  if (!is.numeric(direction) || length(direction) != t) {
    stop(
      "`direction` must be a numeric vector with one entry per trait (length ",
      t,
      ").",
      call. = FALSE
    )
  }
  if (any(!is.finite(direction))) {
    stop("`direction` must contain only finite values.", call. = FALSE)
  }
  # Scale by the largest absolute entry before squaring so a finite direction
  # with very large or very small entries neither overflows nor underflows,
  # matching HSquared.jl's _normalize_beta.
  scale <- max(abs(direction))
  if (scale <= 0) {
    stop("`direction` must be a nonzero direction.", call. = FALSE)
  }
  scaled <- direction / scale
  scaled / sqrt(sum(scaled^2))
}

hs_g_eigen <- function(G) {
  e <- eigen(G, symmetric = TRUE)
  ord <- order(e$values, decreasing = TRUE)
  values <- e$values[ord]
  # Clamp roundoff only. This helper is also used for reaction norms.
  values[values < 0 & values >= -1e-12 * max(abs(G))] <- 0
  vectors <- e$vectors[, ord, drop = FALSE]
  for (j in seq_len(ncol(vectors))) {
    k <- which.max(abs(vectors[, j]))
    if (vectors[k, j] < 0) {
      vectors[, j] <- -vectors[, j]
    }
  }
  list(values = values, vectors = vectors)
}

#' @rdname g_matrix_geometry
#' @export
evolvability <- function(object, direction, ...) {
  UseMethod("evolvability")
}

#' @export
evolvability.default <- function(object, direction, ...) {
  stop("`evolvability()` requires an `hsquared_fit` object.", call. = FALSE)
}

#' @export
evolvability.hsquared_fit <- function(object, direction, ...) {
  G <- hs_fit_genetic_G(object)
  b <- hs_normalize_direction(direction, nrow(G))
  hs_g_variance(G, b)
}

#' @rdname g_matrix_geometry
#' @export
respondability <- function(object, direction, ...) {
  UseMethod("respondability")
}

#' @export
respondability.default <- function(object, direction, ...) {
  stop("`respondability()` requires an `hsquared_fit` object.", call. = FALSE)
}

#' @export
respondability.hsquared_fit <- function(object, direction, ...) {
  G <- hs_fit_genetic_G(object)
  b <- hs_normalize_direction(direction, nrow(G))
  value <- norm(G %*% b, "F")
  if (!is.finite(value)) {
    stop("Respondability is outside the finite range.", call. = FALSE)
  }
  value
}

#' @rdname g_matrix_geometry
#' @export
conditional_evolvability <- function(object, direction, ...) {
  UseMethod("conditional_evolvability")
}

#' @export
conditional_evolvability.default <- function(object, direction, ...) {
  stop(
    "`conditional_evolvability()` requires an `hsquared_fit` object.",
    call. = FALSE
  )
}

#' @export
conditional_evolvability.hsquared_fit <- function(object, direction, ...) {
  hs_g_inverse_metric(object, direction, "conditional evolvability")
}

#' @rdname g_matrix_geometry
#' @export
autonomy <- function(object, direction, ...) {
  UseMethod("autonomy")
}

#' @export
autonomy.default <- function(object, direction, ...) {
  stop("`autonomy()` requires an `hsquared_fit` object.", call. = FALSE)
}

#' @export
autonomy.hsquared_fit <- function(object, direction, ...) {
  hs_g_inverse_metric(object, direction, "autonomy")
}

#' @rdname g_matrix_geometry
#' @export
mean_evolvability <- function(object, ...) {
  UseMethod("mean_evolvability")
}

#' @export
mean_evolvability.default <- function(object, ...) {
  stop(
    "`mean_evolvability()` requires an `hsquared_fit` object.",
    call. = FALSE
  )
}

#' @export
mean_evolvability.hsquared_fit <- function(object, ...) {
  G <- hs_fit_genetic_G(object)
  sum(diag(G) / nrow(G))
}

#' @rdname g_matrix_geometry
#' @export
g_max <- function(object, ...) {
  UseMethod("g_max")
}

#' @export
g_max.default <- function(object, ...) {
  stop("`g_max()` requires an `hsquared_fit` object.", call. = FALSE)
}

#' @export
g_max.hsquared_fit <- function(object, ...) {
  e <- hs_g_eigen(hs_fit_genetic_G(object))
  list(eigenvalue = e$values[[1L]], eigenvector = e$vectors[, 1L])
}

#' @rdname g_matrix_geometry
#' @param normalize For `variance_along_gradient()`, whether to scale
#'   `direction` to unit length first (`TRUE`, the default, which then equals
#'   `evolvability()`); `FALSE` uses `direction` as given, returning the genetic
#'   variance in the raw (un-normalised) selection gradient `beta'G beta`.
#' @export
variance_along_gradient <- function(object, direction, normalize = TRUE, ...) {
  UseMethod("variance_along_gradient")
}

#' @export
variance_along_gradient.default <- function(
  object,
  direction,
  normalize = TRUE,
  ...
) {
  stop(
    "`variance_along_gradient()` requires an `hsquared_fit` object.",
    call. = FALSE
  )
}

#' @export
variance_along_gradient.hsquared_fit <- function(
  object,
  direction,
  normalize = TRUE,
  ...
) {
  G <- hs_fit_genetic_G(object)
  t <- nrow(G)
  if (!isTRUE(normalize) && !isFALSE(normalize)) {
    stop("`normalize` must be TRUE or FALSE.", call. = FALSE)
  }
  if (isTRUE(normalize)) {
    b <- hs_normalize_direction(direction, t)
  } else {
    if (
      !is.numeric(direction) ||
        length(direction) != t ||
        any(!is.finite(direction))
    ) {
      stop(
        "`direction` must be a finite numeric vector with one entry per trait ",
        "(length ",
        t,
        ").",
        call. = FALSE
      )
    }
    b <- direction
  }
  hs_g_variance(G, b)
}
