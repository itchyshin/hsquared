#' Diagnostic plots for a fitted animal model
#'
#' A base-graphics diagnostic plot for `hsquared_fit` objects. Two panels are
#' available:
#'
#' * `type = "variance"` (default) plots the estimated variance components as
#'   points. For a multivariate model, the labels identify both component
#'   and trait. Use `trait` to show one trait in its own units.
#'   When a univariate fit carries the **experimental** variance-component
#'   standard errors (see [variance_component_standard_errors()]), it adds
#'   approximate `+/- 1.96 * SE` whiskers and labels the panel experimental;
#'   those intervals are asymptotic, REML-only, and not coverage-calibrated. The
#'   governing coverage study found under-coverage for the sigma^2_a delta/Wald
#'   interval (worst interior coverage 0.897 at h^2 = 0.5), so no conservative
#'   direction is claimed for the plotted variance-component SE.
#' * `type = "residuals"` plots residuals against fitted values (with a zero
#'   reference line). For a Gaussian multivariate animal model, select one
#'   trait, for example `plot(fit, "residuals", trait = "weight")`. The
#'   conditional fitted value adds the fixed effects, breeding value and,
#'   for a model with [permanent()], the permanent environmental effect.
#'   The plot includes each record with an observed value for that trait.
#'   These in-sample diagnostics do not extend [stats::predict()] to new data.
#'
#' No plotting dependency is added; this uses base graphics only.
#'
#' @param x An `hsquared_fit` object.
#' @param type Which panel to draw: `"variance"` or `"residuals"`.
#' @param ... Passed to the underlying base-graphics call.
#' @param trait Exact response name for a multivariate Gaussian animal model.
#'   Required for its residual plot. Omit for univariate models.
#'
#' @return `x`, invisibly.
#' @export
plot.hsquared_fit <- function(
  x, type = c("variance", "residuals"), ..., trait = NULL
) {
  type <- match.arg(type)
  if (!is.null(trait) || (type == "residuals" && !is.null(x$payload$Y))) {
    hs_plot_check_trait(x, trait)
  }
  if (identical(type, "variance")) {
    hs_plot_variance(x, ..., trait = trait)
  } else {
    hs_plot_residuals(x, ..., trait = trait)
  }
  invisible(x)
}

hs_plot_check_trait <- function(x, trait) {
  targets <- c("multivariate", "multivariate_repeatability")
  if (!isTRUE(x$spec$target %in% targets) ||
      !identical(x$spec$family$family, "gaussian")) {
    stop(
      "Selecting a `trait` requires a multivariate Gaussian animal model.",
      call. = FALSE
    )
  }
  traits <- x$payload$metadata$trait_names
  if (!length(traits) || anyNA(traits) || any(!nzchar(traits)) ||
      anyDuplicated(traits)) {
    stop("The fit lacks unique, nonmissing trait names.", call. = FALSE)
  }
  if (!is.character(trait) || length(trait) != 1L || !trait %in% traits) {
    stop(
      "Set `trait` to one exact response name from ",
      paste(traits, collapse = ", "), ".", call. = FALSE
    )
  }
}

hs_do_graphics_plot <- function(defaults, ...) {
  do.call(graphics::plot, utils::modifyList(defaults, list(...)))
}

hs_plot_variance_data <- function(x, trait = NULL) {
  vc <- x$result$variance_components
  if (is.null(vc) || !all(c("component", "estimate") %in% names(vc))) {
    stop(
      "This `hsquared_fit` has no variance-component estimates to plot.",
      call. = FALSE
    )
  }
  vc$label <- as.character(vc$component)
  if (!is.null(trait)) {
    vc <- vc[vc$trait %in% trait, , drop = FALSE]
    if (!nrow(vc)) {
      stop("No variance components for trait '", trait, "'.", call. = FALSE)
    }
  } else if (!is.null(vc$trait)) {
    vc$label <- paste(vc$label, vc$trait, sep = "\n")
  }
  vc
}

hs_plot_variance <- function(x, ..., trait = NULL) {
  vc <- hs_plot_variance_data(x, trait)
  est <- as.numeric(vc$estimate)
  n <- length(est)

  # Multivariate component names repeat across traits. The univariate
  # component SE table cannot supply a whisker for a specific trait.
  se <- x$result$variance_component_se
  has_se <- is.null(vc$trait) && all(c("component", "se") %in% names(se))
  lo <- hi <- NULL
  if (has_se) {
    idx <- match(vc$label, as.character(se$component))
    se_v <- as.numeric(se$se)[idx]
    lo <- est - 1.96 * se_v
    hi <- est + 1.96 * se_v
  }

  ylim <- range(c(est, lo, hi, 0), na.rm = TRUE)
  main <- if (has_se) {
    "Variance components (experimental +/- 1.96 SE; not coverage-calibrated; asymptotic REML)"
  } else if (!is.null(trait)) {
    paste("Variance components for", trait)
  } else {
    "Variance components"
  }
  hs_do_graphics_plot(
    list(
      x = seq_len(n),
      y = est,
      xlim = c(0.5, n + 0.5),
      ylim = ylim,
      xaxt = "n",
      xlab = "",
      ylab = "variance",
      main = main,
      pch = 19
    ),
    ...
  )
  if (!is.null(vc$trait) && is.null(trait)) {
    # Base axis() silently omits overlapping ticks. Leave room for each
    # two-line label, even when the plot shares a device with other panels.
    width <- max(graphics::strwidth(vc$label, cex = 1))
    graphics::axis(
      1, at = seq_len(n), labels = vc$label, gap.axis = 0,
      cex.axis = min(graphics::par("cex.axis"), 0.9 / width),
      mgp = c(3, 1.5, 0)
    )
  } else {
    graphics::axis(1, at = seq_len(n), labels = vc$label)
  }
  if (has_se) {
    ok <- !is.na(lo) & !is.na(hi)
    graphics::segments(seq_len(n)[ok], lo[ok], seq_len(n)[ok], hi[ok])
  }
  graphics::abline(h = 0, col = "grey70", lty = 3)
  invisible(x)
}

# Match the long result tables to the design columns, never to row position.
hs_plot_effect <- function(tab, trait, keys, field, key = "id", value = "value") {
  rows <- which(tab$trait == trait)
  labels <- tab[[key]][rows]
  idx <- match(keys, labels)
  values <- tab[[value]][rows[idx]]
  if (length(labels) != length(keys) || anyNA(keys) || anyDuplicated(keys) ||
      anyNA(idx) || !is.numeric(values) || any(!is.finite(values))) {
    stop(
      "Cannot match ", field, " to the design for trait '", trait, "'.",
      call. = FALSE
    )
  }
  values
}

hs_plot_mv_residuals <- function(x, trait) {
  p <- x$payload
  r <- x$result
  if (!isTRUE(r$converged)) {
    stop("Residual plots require a converged multivariate fit.", call. = FALSE)
  }
  terms <- p$metadata$fixed_colnames
  traits <- p$metadata$trait_names
  ids <- colnames(p$Z)
  if (is.null(ids)) {
    ids <- p$ids
  }
  if (!is.matrix(p$Y) || ncol(p$Y) != length(traits) ||
      (!is.null(colnames(p$Y)) && !identical(colnames(p$Y), traits)) ||
      (!is.null(colnames(p$X)) && !identical(colnames(p$X), terms)) ||
      !identical(dim(p$X), c(nrow(p$Y), length(terms))) ||
      !identical(dim(p$Z), c(nrow(p$Y), length(ids)))) {
    stop("The multivariate design does not match the responses.", call. = FALSE)
  }
  y <- p$Y[, match(trait, traits)]
  keep <- !is.na(y)
  if (!any(keep)) {
    stop("No observed responses for trait '", trait, "'.", call. = FALSE)
  }
  u <- hs_plot_effect(r$breeding_values, trait, ids, "breeding values")
  # Both random effects in the repeatability model share the animal design.
  if (identical(x$spec$target, "multivariate_repeatability")) {
    u <- u + hs_plot_effect(r$permanent_effects, trait, ids, "permanent effects")
  }
  fitted <- as.numeric(p$Z %*% u)
  if (length(terms)) {
    beta <- hs_plot_effect(
      r$fixed_effects, trait, terms, "fixed effects",
      key = "term", value = "estimate"
    )
    fitted <- fitted + as.numeric(p$X %*% beta)
  }
  fitted <- fitted[keep]
  residuals <- y[keep] - fitted
  if (any(!is.finite(fitted)) || any(!is.finite(residuals))) {
    stop(
      "Non-finite fitted value or residual for trait '", trait, "'.",
      call. = FALSE
    )
  }
  list(fitted = fitted, residuals = residuals)
}

hs_plot_residuals <- function(x, ..., trait = NULL) {
  if (is.null(trait)) {
    fitted <- x$result$predictions$.fitted
    y <- x$payload$y
    if (is.null(fitted) || is.null(y) || length(fitted) != length(y)) {
      stop(
        "This `hsquared_fit` has no fitted values and response to plot ",
        "residuals from.",
        call. = FALSE
      )
    }
    resid <- as.numeric(y) - as.numeric(fitted)
    main <- "Residuals vs fitted"
  } else {
    values <- hs_plot_mv_residuals(x, trait)
    fitted <- values$fitted
    resid <- values$residuals
    main <- paste("Conditional residuals vs fitted for", trait)
  }
  hs_do_graphics_plot(
    list(
      x = as.numeric(fitted),
      y = resid,
      xlab = "fitted",
      ylab = "residual",
      main = main,
      pch = 19
    ),
    ...
  )
  graphics::abline(h = 0, col = "grey70", lty = 3)
  invisible(x)
}
