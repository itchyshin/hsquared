# Paired, internal genomic route assessment (#399). The public fit remains
# authoritative, including its optimizer controls, rescues and endpoint rules.
hs_spectral_eligible <- function(payload, control) {
  n <- length(payload$y)
  identical(payload$relationship, "genomic") &&
    identical(payload$method, "REML") &&
    identical(payload$family, "gaussian") &&
    isTRUE(payload$relationship_source %in% c("markers", "supplied_Ginv")) &&
    identical(control, hs_control(
      engine = "julia", engine_control = list(target = "genomic"),
      se_method = control$se_method
    )) &&
    n > ncol(payload$X) && n <= 2000L &&
    identical(dim(payload$Z), c(n, n)) &&
    Matrix::isDiagonal(payload$Z) && isTRUE(all(Matrix::diag(payload$Z) == 1))
}

hs_spectral_candidate <- function(formula, data, control) {
  spec <- hs_build_model_spec(formula, data, stats::gaussian(), TRUE)
  payload <- hs_build_bridge_payload(spec)
  if (!hs_spectral_eligible(payload, control)) {
    return(list(status = "ineligible"))
  }
  hs_julia_setup(hs_default_julia_project())
  if (!JuliaCall::julia_eval("isdefined(Main, :HSquaredSpectralStudy)")) {
    JuliaCall::julia_source(system.file(
      "julia", "genomic_spectral.jl", package = "hsquared", mustWork = TRUE
    ))
  }
  input <- if (is.null(payload$markers)) payload$Ginv else payload$markers
  trial <- JuliaCall::julia_call(
    "HSquaredSpectralStudy.candidate", payload$y, payload$X, payload$ids,
    payload$relationship_source, as.matrix(input), payload$marker_names,
    payload$ridge, control$se_method
  )
  if (!identical(trial$status, "interior")) {
    return(trial)
  }

  result <- hs_normalize_julia_result(trial$raw, payload)
  if (is.null(result$variance_component_se) || is.null(result$heritability_se) ||
      is.null(result$heritability_interval)) {
    return(list(status = "missing_inference"))
  }
  reported <- c(result$se_method, result$diagnostics$se_method)
  if (length(reported) && !isTRUE(all(reported == control$se_method))) {
    return(list(status = "se_method_mismatch"))
  }
  provenance <- hs_normalize_genomic_provenance(trial$provenance)
  boundary <- hs_normalize_genomic_boundary(trial$boundary)
  payload$relationship_provenance <- provenance
  result$se_method <- result$diagnostics$se_method <- control$se_method
  result$relationship_provenance <- provenance
  result$genomic_boundary <- boundary
  result$variance_components$component[1] <- "genomic"
  result$variance_component_se$component[1] <- "genomic"
  names(result$random_effects) <- "genomic"
  result$diagnostics$variance_components <- "estimated_genomic_spectral_reml"
  h <- result$heritability
  h$term <- "genomic"
  h$estimate <- boundary$profile_ratio
  h$component <- "genomic_variance_ratio"
  for (key in c("relationship_scale", "relationship_source", "relationship_method",
                "allele_frequency_source", "ridge")) {
    h[[key]] <- provenance[[key]]
  }
  h$numerical_estimate <- boundary$numerical_ratio
  result$heritability <- h
  fit <- hs_new_fit(
    spec = list(method = spec$method, family = spec$family, target = "genomic"),
    payload = payload, result = result
  )
  list(status = "interior", fit = fit)
}

# Compare each animal and trait separately. A small average discrepancy can
# hide a large error in one prediction. Allow structural NAs (e.g. supplied
# precision has no marker ridge), never two NaNs or infinities.
hs_spectral_equal <- function(x, y, rtol) {
  if (!identical(names(x), names(y)) || !identical(class(x), class(y)) ||
      !identical(dim(x), dim(y)) || !identical(dimnames(x), dimnames(y)) ||
      length(x) != length(y)) {
    return(FALSE)
  }
  if (is.list(x) && is.list(y)) {
    return(all(vapply(seq_along(x), function(i) {
      hs_spectral_equal(x[[i]], y[[i]], rtol)
    }, logical(1))))
  }
  if (!is.double(x) || !is.double(y)) {
    return(identical(x, y))
  }
  ok <- !is.na(x)
  !any(is.nan(x) | is.nan(y)) && identical(is.na(x), is.na(y)) &&
    all(is.finite(x[ok])) &&
    isTRUE(all(abs(x[ok] - y[ok]) <= 1e-6 + rtol * abs(x[ok])))
}

hs_spectral_mismatches <- function(reference, spectral) {
  x <- reference$result
  y <- spectral$result
  spectral_run <- identical(y$diagnostics$optimizer_status, "spectral_converged") &&
    identical(y$diagnostics$variance_components, "estimated_genomic_spectral_reml") &&
    isTRUE(y$diagnostics$iterations > 0) &&
    identical(y$genomic_boundary$reason, "spectral_interior")
  # Optimizer identity and iteration counts necessarily differ. Convergence,
  # boundary status, SE method and every provenance field must agree.
  for (key in c("optimizer_status", "iterations", "variance_components")) {
    x$diagnostics[[key]] <- y$diagnostics[[key]] <- NULL
  }
  x$genomic_boundary$reason <- y$genomic_boundary$reason <- NULL
  keys <- union(names(x), names(y))
  uncertainty <- c("heritability_se", "variance_component_se", "heritability_interval")
  matches <- vapply(keys, function(key) {
    if (!key %in% names(x) || !key %in% names(y)) {
      return(FALSE)
    }
    if (key == "diagnostics" && !spectral_run) {
      return(FALSE)
    }
    if (key == "relationship_provenance") {
      return(identical(x[[key]], y[[key]]))
    }
    if (key == "loglik") {
      return(isTRUE(abs(x[[key]] - y[[key]]) <= 1e-8 * x$nobs))
    }
    hs_spectral_equal(x[[key]], y[[key]], if (key %in% uncertainty) 1e-4 else 1e-5)
  }, logical(1))
  differing <- keys[!matches]
  if (!identical(reference$payload, spectral$payload)) {
    differing <- c(differing, "payload")
  }
  if (!identical(reference$spec, spectral$spec)) {
    differing <- c(differing, "spec")
  }
  differing
}

hs_genomic_spectral_study <- function(formula, data, control) {
  if (!identical(control$engine, "julia") ||
      !identical(control$engine_control$target, "genomic")) {
    stop("Use hs_control(engine = \"julia\", engine_control = list(target = \"genomic\")).",
         call. = FALSE)
  }
  start <- proc.time()[["elapsed"]]
  reference <- hsquared(formula, data = data, control = control)
  elapsed <- proc.time()[["elapsed"]] - start
  pair <- list(reference = reference, spectral = NULL, status = "ineligible",
               seconds = c(reference = elapsed, spectral = NA_real_))
  status <- reference$result$genomic_boundary$status
  if (!isTRUE(reference$result$converged)) {
    pair$status <- "nonconverged"
    return(pair)
  }
  if (!is.null(status) && !identical(status, "interior")) {
    pair$status <- status
    return(pair)
  }
  if (is.null(status) || !hs_spectral_eligible(reference$payload, control)) {
    return(pair)
  }
  start <- proc.time()[["elapsed"]]
  trial <- hs_spectral_candidate(formula, data, control)
  pair$seconds["spectral"] <- proc.time()[["elapsed"]] - start
  if (!identical(trial$status, "interior")) {
    pair$status <- trial$status
    pair$errors <- trial$errors
    return(pair)
  }
  pair$spectral <- trial$fit
  pair$mismatches <- hs_spectral_mismatches(reference, trial$fit)
  pair$status <- if (length(pair$mismatches)) "mismatch" else "matched"
  pair
}
