#' Experimental calibrated Gaussian pedigree heritability set
#'
#' Fit a univariate Gaussian pedigree model with one record per animal by REML.
#' At each candidate, fit the model with heritability fixed, simulate responses
#' from that fitted model, and compare the constrained and unrestricted refits.
#'
#' @param y Numeric response vector in animal order.
#' @param X Full column rank fixed-effect design with positive residual degrees
#'   of freedom.
#' @param A Symmetric positive semidefinite additive relationship matrix in
#'   the same animal order. Pass the relationship covariance, not its inverse.
#' @param grid Strictly increasing numeric candidates in the range zero to one.
#' @param level Nominal confidence level, strictly between zero and one.
#' @param nsim Positive number of simulated responses per candidate.
#' @param seed Nonnegative integer seed for generated responses.
#' @param draws Optional list of actual response matrices in grid order, each
#'   with one row per animal and `nsim` columns. These replace generated draws.
#'
#' @return A list containing the grid decisions, retained and unresolved runs,
#'   point-fit status, and candidate tests with likelihood ratios and bootstrap
#'   failure counts. Runs describe the tested grid points.
#' @export
calibrated_confset <- function(y, X, A, grid = seq(0, 1, length.out = 41),
                               level = 0.95, nsim = 399L, seed = 1L,
                               draws = NULL) {
  hs_h2_check_grid(grid)
  if (!is.null(dim(grid))) stop("Supply a vector of h2 candidates.")
  if (!is.numeric(level) || length(level) != 1L ||
      !is.finite(level) || level <= 0 || level >= 1) {
    stop("level must lie in (0, 1).")
  }
  is_count <- function(value, minimum) {
    is.numeric(value) && length(value) == 1L && is.finite(value) &&
      value >= minimum && value <= .Machine$integer.max &&
      value == floor(value)
  }
  if (!is_count(nsim, 1)) stop("nsim must be a positive integer.")
  if (!is_count(seed, 0)) stop("seed must be a nonnegative integer.")

  d <- hs_h2_design(X, A)
  if (!is.vector(y) || !is.numeric(y)) stop("y must be a numeric vector.")
  r <- hs_h2_response(d, y)
  if (!is.null(draws)) {
    valid_panel <- function(panel) {
      is.matrix(panel) && is.numeric(panel) &&
        nrow(panel) == length(y) && ncol(panel) == nsim
    }
    if (!is.list(draws) || length(draws) != length(grid) ||
        !all(vapply(draws, valid_panel, logical(1)))) {
      stop("Supply one numeric animal-by-nsim response matrix per candidate.")
    }
  }

  fit <- hs_h2_point(d, r, parameters = TRUE)
  if (fit$status != "ok") {
    result <- hs_h2_invert(grid, rep("unresolved", length(grid)))
    tests <- NULL
  } else {
    if (is.null(draws)) {
      old_seed <- get0(".Random.seed", envir = globalenv(), inherits = FALSE)
      on.exit({
        if (is.null(old_seed)) {
          rm(".Random.seed", envir = globalenv())
        } else {
          assign(".Random.seed", old_seed, envir = globalenv())
        }
      }, add = TRUE)
      set.seed(seed)
      innovations <- matrix(stats::rnorm(length(y) * as.double(nsim)), nrow = length(y))
    }

    tests <- lapply(seq_along(grid), function(i) {
      null <- hs_h2_point(d, r, grid[i], parameters = TRUE)
      responses <- NULL
      if (is.finite(hs_h2_lr(null, fit))) {
        responses <- if (is.null(draws)) {
          tryCatch(hs_h2_draws(d, null, innovations), error = function(error) NULL)
        } else {
          draws[[i]]
        }
        if (is.null(responses)) null$status <- "simulation_failed"
      }
      hs_h2_bootstrap(d, null, fit, responses, 1 - level)
    })
    result <- hs_h2_invert(grid, vapply(tests, `[[`, "", "decision"))
  }
  c(result, list(
    experimental = TRUE, target = "heritability", level = level,
    estimate = if (fit$status == "ok") fit$h2 else NA_real_,
    fit_status = fit$status, fit = fit, tests = tests
  ))
}
