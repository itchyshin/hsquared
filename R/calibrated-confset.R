#' Experimental calibrated Gaussian pedigree covariance sets
#'
#' Fit a univariate Gaussian pedigree model with one record per animal by REML.
#' At each candidate, fit the model with the target fixed, simulate responses
#' from that fitted model, and compare the constrained and unrestricted refits.
#'
#' @param y Numeric response vector in animal order.
#' @param X Full column rank fixed-effect design with positive residual degrees
#'   of freedom.
#' @param A Symmetric positive semidefinite additive relationship matrix in
#'   the same animal order. Pass the relationship covariance, not its inverse.
#' @param grid Strictly increasing candidate values. Heritability defaults to
#'   41 evenly spaced values on [0, 1]. For additive variance supply a finite
#'   grid beginning at zero.
#' @param target Either `"heritability"` or `"additive_variance"`.
#' @param level Nominal confidence level, strictly between zero and one.
#' @param nsim Positive number of simulated responses per candidate.
#' @param seed Nonnegative integer seed for generated responses.
#' @param draws Optional list of actual response matrices in grid order, each
#'   with one row per animal and `nsim` columns. These replace generated draws.
#'
#' @details The additive variance target fixes its candidate in variance units
#'   and refits the residual variance. Larger values beyond a finite variance
#'   grid remain untested.
#'
#' @return A list containing the grid decisions, retained and unresolved runs,
#'   point-fit status, and candidate tests with likelihood ratios and bootstrap
#'   failure counts. Runs describe the tested grid points.
#' @export
calibrated_confset <- function(y, X, A, grid = NULL,
                               level = 0.95, nsim = 399L, seed = 1L,
                               draws = NULL, target = "heritability") {
  target <- match.arg(target, c("heritability", "additive_variance"))
  if (target == "heritability") {
    if (is.null(grid)) grid <- seq(0, 1, length.out = 41)
    hs_h2_check_grid(grid)
    if (!is.null(dim(grid))) stop("Supply a vector of h2 candidates.")
    constrain <- hs_h2_point
    bootstrap <- hs_h2_bootstrap
    simulate <- hs_h2_draws
  } else {
    if (!is.numeric(grid) || !is.null(dim(grid)) || length(grid) < 2L ||
        any(!is.finite(grid)) || grid[1L] != 0 ||
        is.unsorted(grid, strictly = TRUE)) {
      stop("Supply a finite increasing additive variance grid beginning at zero.")
    }
    constrain <- hs_calibrated_additive_point
    bootstrap <- hs_calibrated_additive_bootstrap
    simulate <- hs_calibrated_additive_draws
  }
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
    decisions <- rep("unresolved", length(grid))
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
      null <- constrain(d, r, grid[i], parameters = TRUE)
      responses <- NULL
      if (is.finite(hs_h2_lr(null, fit))) {
        responses <- if (is.null(draws)) {
          tryCatch(simulate(d, null, innovations), error = function(error) NULL)
        } else {
          draws[[i]]
        }
        if (is.null(responses)) null$status <- "simulation_failed"
      }
      bootstrap(d, null, fit, responses, 1 - level)
    })
    decisions <- vapply(tests, `[[`, "", "decision")
  }
  result <- if (target == "heritability") hs_h2_invert(grid, decisions) else
    hs_calibrated_variance_invert(grid, decisions)
  estimate <- if (fit$status != "ok") NA_real_ else
    if (target == "heritability") fit$h2 else fit$va
  c(result, list(
    experimental = TRUE, target = target, level = level, estimate = estimate,
    upper_tail_unresolved = target == "additive_variance",
    fit_status = fit$status, fit = fit, tests = tests
  ))
}

# Optimize the residual variance in its natural coordinates with Va fixed.
hs_calibrated_additive_point <- function(d, response, va, parameters = FALSE) {
  failure <- function(status) list(status = status, loglik = NA_real_, h2 = NA_real_, va = va)
  if (response$status != "ok") return(failure(response$status))
  scalar <- mean(response$z^2)
  spectrum <- va * d$lambda
  constant <- d$logdet + length(spectrum) * log(2 * pi)
  nll <- function(ve) {
    v <- spectrum + ve
    regular <- v > 0
    if (any(!regular)) {
      return(if (any(response$z[!regular] != 0)) Inf else -Inf)
    }
    (constant + sum(log(v) + response$z^2 / v)) / 2
  }
  if (va == 0) {
    ve <- scalar
  } else {
    # Above this scale, d/(Va*max(lambda)+Ve) > sum(z^2)/Ve^2.
    upper <- scalar + sqrt(scalar) * sqrt(scalar + 4 * max(spectrum))
    if (!is.finite(upper) || upper <= 0) return(failure("numerical_failure"))
    mesh <- sort(unique(c(seq(0, 1, length.out = 65), 2^(-40:-1), 1 - 2^(-40:-1))))
    objective <- function(t) nll(t * upper)
    evaluated <- vapply(mesh, objective, numeric(1))
    if (any(is.nan(evaluated))) return(failure("numerical_failure"))
    if (identical(evaluated[1L], -Inf)) return(failure("singular_covariance"))
    best <- which.min(evaluated)
    best_value <- evaluated[best]
    fraction <- mesh[best]
    last <- length(mesh)
    local <- which(evaluated <= c(Inf, evaluated[-last]) &
                     evaluated <= c(evaluated[-1L], Inf))
    for (i in unique(c(1L, local, last))) {
      bracket <- mesh[c(max(1L, i - 1L), min(last, i + 1L))]
      refined <- stats::optimize(objective, bracket, tol = 1e-12)
      if (refined$objective < best_value) {
        best_value <- refined$objective
        fraction <- refined$minimum
      }
    }
    ve <- upper * fraction
    if (ve == 0 && d$singular) return(failure("singular_covariance"))
  }
  loglik <- -nll(ve)
  if (!is.finite(loglik)) return(failure("numerical_failure"))
  total <- va + ve
  out <- list(status = "ok", loglik = loglik, h2 = va / total, va = va,
              ve = ve, total = total)
  if (parameters) {
    V <- va * d$A + ve * diag(nrow(d$A))
    v <- spectrum + ve
    py <- drop(d$K %*% (response$z / v))
    out$beta <- as.numeric(qr.solve(d$X, response$y - V %*% py))
  }
  out
}

hs_calibrated_additive_draws <- function(d, null, innovations) {
  covariance <- null$va * d$A + null$ve * diag(nrow(d$A))
  drop(d$X %*% null$beta) + t(chol(covariance)) %*% innovations
}

hs_calibrated_additive_bootstrap <- function(d, null, fit, Y, alpha) {
  observed <- hs_h2_lr(null, fit)
  if (!is.finite(observed)) return(hs_h2_bootstrap(d, null, fit, Y, alpha))
  rows <- lapply(seq_len(ncol(Y)), function(i) {
    response <- hs_h2_response(d, Y[, i])
    fixed <- hs_calibrated_additive_point(d, response, null$va)
    full <- hs_h2_point(d, response)
    statistic <- hs_h2_lr(fixed, full)
    status <- if (fixed$status != "ok") fixed$status else full$status
    if (status == "ok" && !is.finite(statistic)) status <- "nesting_failure"
    data.frame(null_loglik = fixed$loglik, full_loglik = full$loglik,
               null_status = fixed$status, full_status = full$status,
               status = status, statistic = statistic)
  })
  refits <- do.call(rbind, rows)
  c(list(status = "ok", null = null, observed = observed, Y_boot = Y,
         refits = refits), hs_h2_tail(observed, refits$statistic, alpha))
}

hs_calibrated_variance_invert <- function(grid, decisions) {
  # Map run endpoints by index, without equating distances across unequal grid gaps.
  index <- seq(0, 1, length.out = length(grid))
  result <- hs_h2_invert(index, decisions)
  for (name in c("components", "unresolved")) {
    result[[name]][] <- lapply(result[[name]], function(x) grid[match(x, index)])
  }
  result$total_length <- sum(result$components$upper - result$components$lower)
  result$status <- "unresolved_upper_tail"
  result$grid <- grid
  result
}
