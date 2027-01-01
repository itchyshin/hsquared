#' Post-fit relatedness-corrected marker scan (GWAS)
#'
#' `r lifecycle::badge("experimental")`
#'
#' `gwas()` runs a dense, supplied-variance, relatedness-corrected mixed-model
#' (GLS) Wald marker scan on a fitted Gaussian animal model, reusing the fit's
#' estimated variance components `(sigma^2_a, sigma^2_e)` and pedigree relationship. It is an
#' experimental, validation-scale screen that surfaces the Julia-owned
#' `HSquared.mixed_model_marker_scan()`.
#'
#' **The default `p_value`/`bonferroni_p`/`bh_qvalue` columns are NOT genome-wide
#' calibrated.** They are marker-by-marker Wald (nominal) p-values plus
#' deterministic Bonferroni and Benjamini-Hochberg adjustments over the *supplied*
#' marker set only. Do not report genome-wide significance from those columns.
#'
#' **Genome-wide calibration** is available via `genome_wide = TRUE` (which requires
#' `method = "single"`, the validated fixed-effect scope). It adds a `genome_wide_p`
#' column: the exact per-dataset add-one permutation p-value (the marker is declared
#' genome-wide significant when `genome_wide_p <= alpha`, `alpha = 0.05`). For each
#' analysis the permutation null is rebuilt from the analysed phenotype (`y`
#' permuted conditional on `X`, re-scanned `n_permutations` times), and the
#' genome-wide p is `(1 + #{null max >= observed})/(n_permutations + 1)`. This is the
#' HSquared.jl `genome_wide_marker_scan` engine call, whose family-wise type-I
#' control is validated, for unrelated animals with one record each, at validation
#' and production scale (the per-dataset add-one REBUILD gate; the
#' anti-conservative `(1-alpha)` quantile rule is NOT used). The
#' result carries a `calibration` attribute (method `permutation_addone`,
#' `empirical_type1 = NA` because the per-dataset rule's validity is by construction
#' and externally validated, named in `validation_reference`). SCOPE: fixed-effect /
#' intercept-only; the relatedness-corrected mixed-model genome-wide null is NOT yet
#' calibrated, so `genome_wide = TRUE` is rejected for `method = "mixed"`/`"loco"`.
#'
#' **Unrelated animals with one record each.** The permutation test treats records
#' as interchangeable, so `genome_wide = TRUE` stops when an animal has more than
#' one record, or when two animals with records are related in the fit's pedigree
#' (they share an ancestor, or one is an ancestor of the other). It stops whatever
#' the estimated animal variance is. Animals in the pedigree without records do
#' not matter by themselves. Relatives that are missing from the pedigree are not
#' detected. In a simulation of 1,000 datasets per case (300 records, 300 markers
#' with no effect, 199 permutations, nominal level 0.05), the share of datasets
#' with at least one false positive was:
#'
#' * 0.044 for unrelated animals;
#' * 0.055, 0.240 and 0.509 for full sibs (60 families of 5) at heritability 0,
#'   0.3 and 0.6;
#' * 0.079 and 0.127 for paternal half sibs (60 families of 5) at heritability
#'   0.3 and 0.6;
#' * 0.050, 0.532 and 0.955 for 100 unrelated animals with 3 records each, when
#'   the animal effect held 0, 0.3 and 0.6 of the variance.
#'
#' For related animals or repeated records use `method = "mixed"` and read its
#' `bonferroni_p` column. That is not a calibrated genome-wide test either: the
#' simulation above ran it only with one record each and only at the true
#' variances (0.035 to 0.055 for the sib designs), not at estimated ones.
#'
#' **With unrelated animals and one record each, a default fit is usually
#' refused.** REML cannot separate the animal and residual variances, so
#' `gwas()` usually stops because the fit did not converge. Supply the two
#' variances when you fit the model:
#'
#' ```
#' hsquared(
#'   y ~ animal(1 | id, pedigree = ped),
#'   data = dat,
#'   control = hs_control(engine = "julia", engine_control = list(
#'     target = "henderson_mme",
#'     variance_components = c(sigma_a2 = 0.5, sigma_e2 = 0.5)
#'   ))
#' )
#' ```
#'
#' `genome_wide_p` does not depend on the values you supply.
#'
#' **With `genome_wide = TRUE`, the nominal columns are those of the plain
#' `method = "single"` scan.** The `se`, `z`, `chisq`, `lod`, `p_value`,
#' `bonferroni_p` and `bh_qvalue` columns use each marker regression's own
#' residual variance, so they do not depend on the variances you supply either.
#' They are still not genome-wide calibrated: read genome-wide significance from
#' `genome_wide_p`. The `threshold` in the `calibration` attribute is on the scale
#' of the `lod` column. It is the 95% point of the permutation maxima, for
#' display; `genome_wide_p` is the decision rule, and the two can disagree close
#' to the limit. When only a marker that fits the phenotype exactly could reach
#' the threshold, it is the largest number the computer can hold.
#'
#' A leave-one-group-out (LOCO) scan is available with `method = "loco"` and a
#' `marker_groups` argument: when a marker is tested, the genomic relationship
#' correction is built from the markers **not** in that marker's group (e.g. its
#' chromosome), so the marker's own signal does not leak into the background
#' relationship. The LOCO relationship is **genomic** (VanRaden) while the reused
#' variance components are **pedigree**-estimated -- a scale mismatch that keeps
#' this validation-scale (see `method`).
#'
#' @param object A fitted Gaussian animal model (`hsquared_fit` from the default
#'   pedigree path); its variance components and pedigree relationship are reused
#'   so the scan is conditioned on the same covariance the model was fit under.
#'   The scan uses only the `animal` and `residual` variances. A fit that also
#'   has another variance component (a `permanent()` or `common_env()` effect, or a
#'   second random effect) is refused by `method = "mixed"`, `"loco"` and `genome_wide = TRUE`, because
#'   the scan would ignore that variance and report standard errors that could be
#'   too small. Use a fit with only the animal effect; the variance you leave out
#'   then goes into the animal variance, the residual, or both, so do not read
#'   heritability from that fit. `method = "single"` without `genome_wide` reads
#'   neither variance, so it works on such a fit and gives the same scan as the
#'   animal-only fit. Direct-maternal and random-regression fits are refused by
#'   every method.
#' @param markers A numeric matrix of marker dosages from 0 to 2 with one row per animal in
#'   the fit's pedigree and one column per marker. Row names are required and
#'   must match the fit's pedigree IDs exactly; they are reordered to the fit's
#'   normalized pedigree.
#' @param marker_ids Optional marker names. Defaults to the `markers` column
#'   names, then to sequential IDs. Names must be present and nonblank.
#' @param method `"mixed"` (default) for the relatedness-corrected mixed-model
#'   (GLS) scan with one whole-pedigree relationship correction across all
#'   markers; `"single"` for the relatedness-**un**corrected single-marker (OLS)
#'   scan (a naive screen useful mainly as a contrast -- it is more inflated by
#'   relatedness than the mixed scan); or `"loco"` for a leave-one-group-out scan
#'   with a per-group **genomic** relationship correction (requires
#'   `marker_groups`). The LOCO scan reuses the pedigree fit's variance components
#'   while correcting with a genomic relationship (a scale mismatch), so it is
#'   validation-scale and uncalibrated like the others.
#' @param marker_groups Required for `method = "loco"` (and only then): a vector
#'   with one group label per marker column (for example a chromosome label).
#'   Markers in a group are tested with a genomic relationship built from all
#'   **other** groups. Needs at least two distinct, non-missing labels.
#' @param genome_wide Logical; if `TRUE` (requires `method = "single"`, an
#'   intercept-only fixed-effect design, and unrelated animals with one record
#'   each), add a genome-wide-calibrated `genome_wide_p` column via the exact
#'   per-dataset add-one permutation rule (see Details). Defaults to `FALSE`
#'   (nominal p-values only). A fit with covariates is refused: that scope is not
#'   type-I-control validated. A fit with related animals or repeated records is
#'   refused: the permutation test reports too many false positives there.
#' @param n_permutations Number of permutations for the genome-wide null when
#'   `genome_wide = TRUE` (default 1000). The add-one floor is `1/(n_permutations+1)`.
#' @param seed Integer RNG seed for the genome-wide permutation null (default 1), so
#'   the `genome_wide_p` column is reproducible for a given Julia version.
#' @param ... Unused.
#'
#' @return An `hs_gwas` data frame with one row per marker: `marker`, `effect`,
#'   `se`, `z`, `chisq`, `p_value`, `bonferroni_p`, `bh_qvalue`, `lod` (and, when
#'   `genome_wide = TRUE`, `genome_wide_p`), carrying a `scan_method` attribute (and,
#'   when `genome_wide = TRUE`, a `calibration` attribute). Its `print()` method
#'   restates the uncalibrated-significance caveat for the nominal columns (and, for
#'   `method = "single"`, the absence of any relatedness correction; for
#'   `method = "loco"`, the genomic-vs-pedigree scale mismatch).
#' @export
gwas <- function(
  object,
  markers,
  marker_ids = NULL,
  method = c("mixed", "single", "loco"),
  marker_groups = NULL,
  genome_wide = FALSE,
  n_permutations = 1000L,
  seed = 1L,
  ...
) {
  UseMethod("gwas")
}

#' @export
gwas.default <- function(
  object,
  markers,
  marker_ids = NULL,
  method = c("mixed", "single", "loco"),
  marker_groups = NULL,
  ...
) {
  stop(
    "`gwas()` requires a fitted Gaussian animal model (`hsquared_fit`).",
    call. = FALSE
  )
}

#' @export
gwas.hsquared_fit <- function(
  object,
  markers,
  marker_ids = NULL,
  method = c("mixed", "single", "loco"),
  marker_groups = NULL,
  genome_wide = FALSE,
  n_permutations = 1000L,
  seed = 1L,
  ...
) {
  method <- match.arg(method)
  genome_wide <- isTRUE(genome_wide)
  if (genome_wide) {
    # The genome-wide permutation calibration is validated for the FIXED-effect
    # scan only (the exact per-dataset add-one rule; HSquared.jl REBUILD gate). The
    # relatedness-corrected mixed-model / LOCO genome-wide null is a different,
    # not-yet-validated calibration, so `genome_wide = TRUE` requires `method = "single"`.
    if (!identical(method, "single")) {
      stop(
        "`genome_wide = TRUE` is supported only for `method = \"single\"` (the ",
        "validated fixed-effect permutation calibration). The relatedness-corrected ",
        "mixed-model / LOCO genome-wide null is not yet calibrated.",
        call. = FALSE
      )
    }
    n_permutations <- as.integer(n_permutations)
    if (
      length(n_permutations) != 1L ||
        is.na(n_permutations) ||
        n_permutations < 1L
    ) {
      stop("`n_permutations` must be a positive whole number.", call. = FALSE)
    }
    seed <- as.integer(seed)
    if (length(seed) != 1L || is.na(seed)) {
      stop("`seed` must be a single integer.", call. = FALSE)
    }
  }
  # `method = "single"` without `genome_wide` reads neither variance (it uses its
  # own OLS residual variance); every other path passes the fit's variances to
  # the engine.
  uses_variances <- !identical(method, "single") || genome_wide
  hs_validate_gwas_fit(object, uses_variances = uses_variances)
  payload <- object$payload
  if (genome_wide) {
    hs_validate_gwas_genome_wide_design(payload$X)
    hs_validate_gwas_genome_wide_records(payload$Z, payload$pedigree)
  }
  if (uses_variances) {
    vc <- object$result$variance_components
    sigma_a2 <- vc$estimate[vc$component == "animal"]
    sigma_e2 <- vc$estimate[vc$component == "residual"]
    if (
      !is.numeric(vc$estimate) || length(sigma_a2) != 1L || length(sigma_e2) != 1L ||
        !is.finite(sigma_a2) || sigma_a2 < 0 || !is.finite(sigma_e2) || sigma_e2 <= 0
    ) {
      stop(
        "`gwas()` needs finite variances, one nonnegative animal variance ",
        "and one positive residual variance. Inspect `variance_components(fit)`.",
        call. = FALSE
      )
    }
  }

  markers <- hs_validate_gwas_markers(markers, payload)
  marker_ids <- hs_gwas_marker_ids(marker_ids, markers)
  marker_groups <- hs_gwas_marker_groups(marker_groups, markers, method)

  project <- hs_default_julia_project()
  if (!hs_julia_bridge_available(project)) {
    stop(
      "The experimental Julia bridge requires Julia, the `JuliaCall` R ",
      "package, and a local `HSquared.jl` project.",
      call. = FALSE
    )
  }
  markers_rec <- as.matrix(payload$Z %*% markers)
  # X'V^-1 X loses precision for predictors with a large offset (e.g. dates).
  # Subtracting the mean preserves the fixed-effect space only with an intercept.
  X <- payload$X
  if (ncol(X) > 1L && all(is.finite(X))) {
    intercept <- colSums(X == 1) == nrow(X)
    if (any(intercept) && any(!intercept)) {
      covariates <- X[, !intercept, drop = FALSE]
      X[, !intercept] <- sweep(covariates, 2L, colMeans(covariates))
    }
  }
  if (identical(method, "single") && !genome_wide) {
    single_sigma_e2 <- hs_gwas_single_ols_residual_mse(payload$y, X, markers_rec)
  }

  hs_julia_setup(project)
  JuliaCall::julia_assign("hsq_y", payload$y)
  JuliaCall::julia_assign("hsq_X", X)
  JuliaCall::julia_assign("hsq_markers", markers_rec)
  if (uses_variances) {
    JuliaCall::julia_assign("hsq_sigma_e2", as.numeric(sigma_e2))
  }
  hs_julia_assign_strings("hsq_marker_ids", marker_ids)
  if (genome_wide) {
    genome_wide_raw <- hs_gwas_genome_wide_test(n_permutations, seed)
    calibration <- hs_validate_gwas_calibration_metadata(
      hs_gwas_genome_wide_calibration(
        genome_wide_raw, n_permutations, seed, marker_ids
      ),
      scan_method = method
    )
    single_sigma_e2 <- hs_gwas_single_ols_residual_mse(payload$y, X, markers_rec)
  }
  if (!identical(method, "single")) {
    hs_julia_assign_sparse_csc("hsq_Z", payload$Z)
    JuliaCall::julia_assign("hsq_sigma_a2", as.numeric(sigma_a2))
    if (identical(method, "mixed")) {
      JuliaCall::julia_assign("hsq_id", payload$pedigree$id)
      JuliaCall::julia_assign(
        "hsq_sire",
        hs_parent_for_julia(payload$pedigree$sire)
      )
      JuliaCall::julia_assign(
        "hsq_dam",
        hs_parent_for_julia(payload$pedigree$dam)
      )
      setup <- paste(
        "hsq_ped = HSquared.normalize_pedigree(hsq_id, hsq_sire, hsq_dam);",
        "hsq_Ainv = HSquared.pedigree_inverse(hsq_ped);"
      )
      scan <- "HSquared.mixed_model_marker_scan(y, hsq_X, hsq_Z, hsq_Ainv,"
    } else {
      # Construct LOCO relationships on animals, test markers on records.
      JuliaCall::julia_assign("hsq_markers_animal", markers)
      JuliaCall::julia_assign("hsq_groups", marker_groups)
      setup <- paste(
        "hsq_prec = HSquared.loco_relationship_precisions(",
        "hsq_markers_animal, hsq_groups);"
      )
      scan <- paste(
        "HSquared.loco_mixed_model_marker_scan(y, hsq_X, hsq_Z,",
        "hsq_prec, hsq_groups,"
      )
    }
    # The GLS information w'Pw scales as 1 / variance. Work in common
    # units so the engine's absolute collinearity check is independent of
    # the trait units. Only the effect and its SE need converting back.
    variance_scale <- max(sigma_a2, sigma_e2)
    JuliaCall::julia_assign("hsq_variance_scale", variance_scale)
    scan_cmd <- paste(
      setup,
      "hsq_scan = let v = hsq_variance_scale;",
      "y = hsq_y ./ sqrt(v);",
      "HSquared.marker_scan_result_payload(",
      scan, "hsq_markers, hsq_sigma_a2 / v, hsq_sigma_e2 / v;",
      "marker_ids = hsq_marker_ids)) end;"
    )
  } else {
    # relatedness-UNcorrected single-marker (OLS) scan: no Z / Ainv / sigma_a2.
    # `genome_wide = TRUE` reports the same columns beside `genome_wide_p`.
    JuliaCall::julia_assign("hsq_single_sigma_e2", single_sigma_e2)
    scan_cmd <- paste(
      "hsq_single_scans = [HSquared.single_marker_scan(",
      "hsq_y, hsq_X, hsq_markers[:, j:j];",
      "sigma_e2 = hsq_single_sigma_e2[j], marker_ids = hsq_marker_ids[j:j])",
      "for j in axes(hsq_markers, 2)];",
      "hsq_scan = (",
      "marker_ids = [only(s.marker_ids) for s in hsq_single_scans],",
      "effects = [only(s.effects) for s in hsq_single_scans],",
      "standard_errors = [only(s.standard_errors) for s in hsq_single_scans],",
      "z_scores = [only(s.z_scores) for s in hsq_single_scans],",
      "chisq = [only(s.chisq) for s in hsq_single_scans],",
      "p_values = [only(s.p_values) for s in hsq_single_scans],",
      "bonferroni_p_values = [only(s.p_values) for s in hsq_single_scans],",
      "bh_q_values = [only(s.p_values) for s in hsq_single_scans],",
      "lod_scores = [only(s.lod_scores) for s in hsq_single_scans]);"
    )
  }
  JuliaCall::julia_command(paste(
    scan_cmd,
    "hsq_gwas_raw = Dict{String,Any}(",
    "\"marker_ids\" => string.(collect(hsq_scan.marker_ids)),",
    "\"n_markers\" => length(hsq_scan.marker_ids),",
    "\"effects\" => collect(Float64, hsq_scan.effects),",
    "\"standard_errors\" => collect(Float64, hsq_scan.standard_errors),",
    "\"z_scores\" => collect(Float64, hsq_scan.z_scores),",
    "\"chisq\" => collect(Float64, hsq_scan.chisq),",
    "\"p_values\" => collect(Float64, hsq_scan.p_values),",
    "\"bonferroni_p_values\" => collect(Float64, hsq_scan.bonferroni_p_values),",
    "\"bh_q_values\" => collect(Float64, hsq_scan.bh_q_values),",
    "\"lod_scores\" => collect(Float64, hsq_scan.lod_scores)",
    ");"
  ))
  raw <- JuliaCall::julia_eval("hsq_gwas_raw")
  if (identical(method, "single")) {
    raw$bonferroni_p_values <- stats::p.adjust(
      raw$p_values, method = "bonferroni"
    )
    raw$bh_q_values <- stats::p.adjust(raw$p_values, method = "BH")
  } else {
    raw$effects <- raw$effects * sqrt(variance_scale)
    raw$standard_errors <- raw$standard_errors * sqrt(variance_scale)
  }
  if (genome_wide) {
    raw$genome_wide_p_values <- genome_wide_raw$genome_wide_p_values
    calibration$threshold <- hs_gwas_lod_threshold(
      genome_wide_raw$genome_wide_threshold,
      genome_wide_raw$chisq,
      raw$lod_scores,
      payload$y,
      sigma_e2
    )
    raw$calibration <- calibration
  }
  hs_normalize_gwas_result(raw, method = method, marker_ids = marker_ids)
}

# JuliaCall turns a length-one character vector into a plain Julia string. The
# engine needs a vector of names also when there is only one marker.
hs_julia_assign_strings <- function(name, x) {
  JuliaCall::julia_assign(name, as.character(x))
  JuliaCall::julia_command(sprintf(
    "%1$s = %1$s isa AbstractString ? [%1$s] : %1$s;",
    name
  ))
}

# The genome-wide permutation test: the exact per-dataset add-one rule
# (`genome_wide_marker_scan`), the HSquared.jl REBUILD-gate-validated procedure.
# It reads the `hsq_*` inputs already assigned in Julia. The RNG is pinned
# (MersenneTwister(seed)) so the permutation null is reproducible. `chisq` and
# `genome_wide_threshold` are on the scale of the fit's residual variance.
hs_gwas_genome_wide_test <- function(n_permutations, seed) {
  JuliaCall::julia_assign("hsq_nperm", as.integer(n_permutations))
  JuliaCall::julia_assign("hsq_alpha", 0.05)
  JuliaCall::julia_assign("hsq_seed", as.integer(seed))
  JuliaCall::julia_command(paste(
    "import Random;",
    "hsq_scan = HSquared.genome_wide_marker_scan(",
    "hsq_y, hsq_X, hsq_markers;",
    "n_permutations = hsq_nperm, alpha = hsq_alpha, sigma_e2 = hsq_sigma_e2,",
    "marker_ids = hsq_marker_ids, rng = Random.MersenneTwister(hsq_seed));",
    "hsq_genome_wide_raw = Dict{String,Any}(",
    "\"marker_ids\" => string.(collect(hsq_scan.marker_ids)),",
    "\"chisq\" => collect(Float64, hsq_scan.chisq),",
    "\"genome_wide_p_values\" => collect(Float64, hsq_scan.genome_wide_p_values),",
    "\"genome_wide_threshold\" => hsq_scan.genome_wide_threshold,",
    "\"n_permutations\" => hsq_scan.n_permutations,",
    "\"alpha\" => hsq_scan.alpha,",
    "\"calibration_method\" => string(hsq_scan.calibration.method),",
    "\"marker_panel_mode\" => string(hsq_scan.calibration.marker_panel_mode));"
  ))
  JuliaCall::julia_eval("hsq_genome_wide_raw")
}

# Calibration metadata for the per-dataset permutation rule. It has no per-call
# empirical type-I (validity is by construction + externally validated), so
# `empirical_type1 = NA` and `validation_reference` names the HSquared.jl
# type-I-control gate. The engine's chi-square threshold is divided by 2 log(10);
# hs_gwas_lod_threshold() then moves it to the scale of the `lod` column.
hs_gwas_genome_wide_calibration <- function(raw, n_permutations, seed, marker_ids) {
  # These rows are joined to a separate OLS scan. Verify the permutation
  # run itself before attaching the engine's type-I validation reference.
  expected <- list(
    marker_ids = marker_ids,
    calibration_method = "permutation_addone",
    marker_panel_mode = "fixed",
    alpha = 0.05,
    n_permutations = as.double(n_permutations)
  )
  for (field in names(expected)) {
    actual <- raw[[field]]
    if (is.integer(actual)) {
      actual <- as.double(actual)
    }
    if (!identical(actual, expected[[field]])) {
      stop("Unexpected GWAS permutation `", field, "`.", call. = FALSE)
    }
  }
  chisq <- raw[["chisq"]]
  if (
    !is.numeric(chisq) || length(chisq) != length(marker_ids) ||
      any(!is.finite(chisq) | chisq < 0)
  ) {
    stop("GWAS permutation chisq must be nonnegative, one per marker.", call. = FALSE)
  }
  p <- raw[["genome_wide_p_values"]]
  if (
    !is.numeric(p) || length(p) != length(marker_ids) ||
      any(!is.finite(p) | p <= 0 | p > 1) ||
      any(p != round(p * (1 + n_permutations)) / (1 + n_permutations))
  ) {
    stop(
      "GWAS genome_wide_p_values must contain one add-one p-value per marker.",
      call. = FALSE
    )
  }
  list(
    calibration_method = raw$calibration_method,
    threshold_scale = "lod",
    threshold = (raw$genome_wide_threshold %||% NA_real_) / (2 * log(10)),
    alpha = raw$alpha,
    empirical_type1 = NA_real_,
    marker_panel_mode = raw$marker_panel_mode,
    scan_method = "single",
    n_replicates = raw$n_permutations,
    seed = seed,
    engine = "HSquared.genome_wide_marker_scan",
    package_version = as.character(utils::packageVersion("hsquared")),
    validation_reference = paste0(
      "HSquared.jl production REBUILD gate ",
      "(https://github.com/itchyshin/HSquared.jl/blob/main/sim/phase5_qtl_rebuild_production_gate.jl): per-dataset add-one ",
      "permutation type-I 0.0504/0.0542 at alpha=0.05 (fixed-effect, ",
      "intercept-only, unrelated animals with one record each); ",
      "the (1-alpha) quantile rule is anti-conservative (#202)."
    )
  )
}

# The engine's threshold is a chi-square at the fit's residual variance:
# threshold * sigma_e2 is the sum of squares a marker must explain (`ssr`). The
# `lod` column divides by each regression's own residual variance,
# (sst - ssr) / (n - 2) for an intercept-only design, so the same `ssr` gives
# chi-square ssr * (n - 2) / (sst - ssr). That rises with `ssr`, so the markers
# keep their order. When only an exact fit reaches the threshold it has no finite
# value there, and the largest number stands for it.
# `chisq` is the engine's column and `lod` the reported one. The last lines
# keep `lod >= threshold` equal to `chisq >= threshold` at ties, where the two
# calculations can round differently. Markers tied to within 1e-12 that the
# engine's rounding put on both sides all reach the new threshold.
hs_gwas_lod_threshold <- function(threshold, chisq, lod, y, sigma_e2) {
  ssr <- threshold * sigma_e2
  sst <- sum((y - mean(y))^2)
  moved <- if (sst - ssr > 1e-10 * sst) {
    ssr * (length(y) - 2) / (sst - ssr) / (2 * log(10))
  } else {
    .Machine$double.xmax
  }
  reached <- chisq >= threshold
  tied <- abs(chisq - threshold) <= 1e-12 * threshold
  if (any(reached & tied)) {
    reached <- reached | tied
  }
  moved <- max(moved, lod[!reached] * (1 + .Machine$double.eps))
  min(moved, lod[reached])
}

# A gwas() fit must be the default univariate Gaussian pedigree animal model:
# it reuses the fit's pedigree relationship and additive/residual variance
# components for a relatedness-corrected scan.
hs_validate_gwas_fit <- function(object, uses_variances = TRUE) {
  family <- object$spec$family$family %||% "gaussian"
  if (!identical(family, "gaussian")) {
    stop(
      "`gwas()` reuses an additive/residual variance decomposition, so it needs ",
      "a Gaussian animal-model fit; `",
      family,
      "` fits are not supported.",
      call. = FALSE
    )
  }
  if (hs_fit_not_converged(object)) {
    stop(
      "`gwas()` cannot use this fit because it did not converge; its variance ",
      "components are not valid inputs for a marker scan. Inspect ",
      "`fit_diagnostics(fit)` before running `gwas()`.",
      call. = FALSE
    )
  }
  payload <- object$payload
  if (
    is.null(payload$pedigree) ||
      is.null(payload$Z) ||
      is.null(payload$y) ||
      is.null(payload$X)
  ) {
    stop(
      "`gwas()` requires a fitted pedigree animal model (the default ",
      "`hsquared(y ~ ... + animal(1 | id, pedigree = ped))` path).",
      call. = FALSE
    )
  }
  vc <- object$result$variance_components
  if (
    is.null(vc) ||
      !is.data.frame(vc) ||
      !all(c("animal", "residual") %in% vc$component)
  ) {
    stop(
      "`gwas()` needs a fit reporting `animal` and `residual` variance ",
      "components; multivariate, genomic, single-step, SNP-BLUP, and ",
      "second-effect fits are not supported.",
      call. = FALSE
    )
  }
  # A fit with animal and residual plus another variance would be scanned on
  # animal and residual alone; refuse it instead of dropping the extra variance.
  # The plain single-marker scan reads neither variance, so it is not refused.
  ignored <- setdiff(as.character(vc$component), c("animal", "residual"))
  if (uses_variances && length(ignored) > 0L) {
    stop(
      "`gwas()` uses only the `animal` and `residual` variances. This fit ",
      "also has ",
      paste0("`", ignored, "`", collapse = ", "),
      ", which the scan would ignore, so its standard errors and p-values ",
      "could be too small. Use a fit with only the animal effect instead, ",
      "for example `y ~ animal(1 | id, pedigree = ped)`; the variance you left ",
      "out then goes into the animal variance, the residual, or both, so do ",
      "not read heritability from the animal-only fit.",
      call. = FALSE
    )
  }
  invisible(TRUE)
}

hs_gwas_single_ols_residual_mse <- function(y, X, markers) {
  centered_markers <- sweep(markers, 2L, colMeans(markers), FUN = "-")
  vapply(
    seq_len(ncol(centered_markers)),
    function(j) {
      design <- cbind(X, centered_markers[, j])
      fit <- stats::lm.fit(design, y)
      residual_df <- length(y) - fit$rank
      if (residual_df < 1L) {
        stop(
          "The single-marker OLS regression has no residual degrees of freedom.",
          call. = FALSE
        )
      }
      mse <- sum(fit$residuals^2) / residual_df
      if (!is.finite(mse) || mse <= 0) {
        stop(
          "The single-marker OLS residual mean square must be positive and finite.",
          call. = FALSE
        )
      }
      mse
    },
    numeric(1L)
  )
}

# genome_wide = TRUE reuses the engine's intercept-only type-I evidence. A
# supplied-covariate X is accepted by the Julia scan as an experimental
# residual-permutation utility, but R must not attach that validated claim.
hs_validate_gwas_genome_wide_design <- function(X) {
  intercept_only <- is.matrix(X) &&
    ncol(X) == 1L &&
    length(X) > 0L &&
    all(is.finite(X)) &&
    max(abs(X - 1)) <= 1e-12
  if (isTRUE(intercept_only)) {
    return(invisible(TRUE))
  }
  stop(
    "`genome_wide = TRUE` is validated for an intercept-only design ",
    "(`y ~ animal(...)`). This fit has covariates; supplied-covariate X is ",
    "an experimental residual-permutation utility and is not type-I-control ",
    "validated. Refit without covariates or run `genome_wide = FALSE`.",
    call. = FALSE
  )
}

# The permutation test treats records as interchangeable, so genome_wide = TRUE
# needs one record per animal and no two recorded animals with an additive
# relationship above 0: no shared ancestor, and neither an ancestor of the other.
# Records are taken in order. The first one that is related to an earlier one
# stops the walk, and is named with the earliest record it is related to.
hs_validate_gwas_genome_wide_records <- function(Z, pedigree) {
  entries <- Matrix::summary(methods::as(
    methods::as(Z, "CsparseMatrix"),
    "generalMatrix"
  ))
  entries <- entries[entries$x != 0, ]
  animals <- entries$j[order(entries$i)]
  ids <- as.character(pedigree$id)
  repeated <- anyDuplicated(animals)
  if (repeated > 0L) {
    stop(
      "`genome_wide = TRUE` needs one record per animal and unrelated ",
      "animals. Animal `",
      ids[[animals[[repeated]]]],
      "` has more than one record. The permutation test treats records as ",
      "interchangeable, so with repeated records it reports too many false ",
      "positives. Use `method = \"mixed\"` and read its `bonferroni_p` column ",
      "instead.",
      call. = FALSE
    )
  }
  # Every unknown-parent code matches no ID and becomes NA. Matching by ID does
  # not depend on parents being listed before their offspring.
  sire <- match(as.character(pedigree$sire), ids)
  dam <- match(as.character(pedigree$dam), ids)
  # `reached[a]` is the record whose animal is, or descends from, animal `a`.
  # Until a related pair appears the records share nobody, so each animal is
  # walked once, and an animal already reached needs no walk past it.
  reached <- integer(length(ids))
  for (record in seq_along(animals)) {
    line <- animals[[record]]
    related <- integer()
    while (length(line) > 0L) {
      owner <- reached[line]
      related <- c(related, owner[owner != 0L & owner != record])
      line <- unique(line[owner == 0L])
      reached[line] <- record
      line <- c(sire[line], dam[line])
      line <- line[!is.na(line)]
    }
    if (length(related) > 0L) {
      stop(
        "`genome_wide = TRUE` needs one record per animal and unrelated ",
        "animals. Animals `",
        ids[[animals[[min(related)]]]],
        "` and `",
        ids[[animals[[record]]]],
        "` are related in the pedigree. The permutation test treats records ",
        "as interchangeable, so with related animals it reports too many false ",
        "positives. Use `method = \"mixed\"` and read its `bonferroni_p` column ",
        "instead.",
        call. = FALSE
      )
    }
  }
  invisible(TRUE)
}

hs_validate_gwas_markers <- function(markers, payload) {
  if (is.null(markers)) {
    stop("`markers` is required.", call. = FALSE)
  }
  markers <- as.matrix(markers)
  if (!is.numeric(markers)) {
    stop("`markers` must be a numeric matrix.", call. = FALSE)
  }
  n_animals <- length(payload$pedigree$id)
  if (nrow(markers) != n_animals) {
    stop(
      "`markers` must have one row per animal in the fit's pedigree (",
      n_animals,
      " rows, in pedigree order); got ",
      nrow(markers),
      ".",
      call. = FALSE
    )
  }
  marker_ids <- rownames(markers)
  if (is.null(marker_ids)) {
    stop(
      "`markers` must have row names matching the fit's pedigree IDs so they ",
      "can be reordered to normalized pedigree order.",
      call. = FALSE
    )
  }
  if (
    any(is.na(marker_ids)) ||
      any(!nzchar(marker_ids)) ||
      anyDuplicated(marker_ids) > 0L
  ) {
    stop(
      "`markers` row names must be unique, non-missing, and nonempty.",
      call. = FALSE
    )
  }
  pedigree_ids <- as.character(payload$pedigree$id)
  if (!setequal(marker_ids, pedigree_ids)) {
    stop(
      "`markers` row names must match the fit's pedigree IDs exactly.",
      call. = FALSE
    )
  }
  markers <- markers[match(pedigree_ids, marker_ids), , drop = FALSE]
  if (ncol(markers) < 1L) {
    stop("`markers` must have at least one marker column.", call. = FALSE)
  }
  if (any(!is.finite(markers))) {
    stop("`markers` must contain only finite dosages.", call. = FALSE)
  }
  if (any(markers < 0 | markers > 2)) {
    stop("`markers` must contain dosages in [0, 2].", call. = FALSE)
  }
  storage.mode(markers) <- "double"
  markers
}

hs_gwas_marker_ids <- function(marker_ids, markers) {
  if (!is.null(marker_ids)) {
    if (length(marker_ids) != ncol(markers)) {
      stop(
        "`marker_ids` must have one entry per marker column (",
        ncol(markers),
        ").",
        call. = FALSE
      )
    }
    return(hs_gwas_labels(marker_ids, "marker_ids"))
  }
  labels <- colnames(markers)
  if (is.null(labels) || length(labels) != ncol(markers)) {
    labels <- as.character(seq_len(ncol(markers)))
  }
  hs_gwas_labels(labels, "colnames")
}

hs_gwas_labels <- function(x, field) {
  if (anyNA(x)) {
    stop("`", field, "` must not contain missing values.", call. = FALSE)
  }
  labels <- as.character(x)
  if (any(!nzchar(trimws(labels)))) {
    stop("`", field, "` must not contain empty labels.", call. = FALSE)
  }
  labels
}

# LOCO needs one group label per marker column; the genomic relationship for a
# marker is built from all OTHER groups, so at least two distinct groups are
# required. marker_groups is meaningful only for method = "loco".
hs_gwas_marker_groups <- function(marker_groups, markers, method) {
  if (!identical(method, "loco")) {
    if (!is.null(marker_groups)) {
      stop(
        "`marker_groups` is only used when `method = \"loco\"`.",
        call. = FALSE
      )
    }
    return(NULL)
  }
  if (is.null(marker_groups)) {
    stop(
      "`method = \"loco\"` requires `marker_groups` (one group label per ",
      "marker column, e.g. a chromosome).",
      call. = FALSE
    )
  }
  if (length(marker_groups) != ncol(markers)) {
    stop(
      "`marker_groups` must have one entry per marker column (",
      ncol(markers),
      "); got ",
      length(marker_groups),
      ".",
      call. = FALSE
    )
  }
  if (any(is.na(marker_groups))) {
    stop("`marker_groups` must not contain missing labels.", call. = FALSE)
  }
  groups <- as.character(marker_groups)
  if (any(!nzchar(trimws(groups)))) {
    stop("`marker_groups` must not contain empty labels.", call. = FALSE)
  }
  if (length(unique(groups)) < 2L) {
    stop(
      "LOCO needs at least two distinct marker groups (a marker's relationship ",
      "correction is built from the other groups).",
      call. = FALSE
    )
  }
  groups
}

hs_normalize_gwas_result <- function(raw, method = "mixed", marker_ids = NULL) {
  # Never let data.frame() recycle a shortened statistic across marker rows.
  ids <- hs_gwas_labels(raw[["marker_ids"]], "marker_ids")
  n <- length(ids)
  if (n == 0L || (!is.null(marker_ids) && !identical(ids, as.character(marker_ids)))) {
    stop("GWAS marker_ids must match the supplied marker order.", call. = FALSE)
  }
  count <- raw[["n_markers"]]
  if (!is.null(count) && (!is.numeric(count) || !isTRUE(count == n))) {
    stop("GWAS n_markers must match the marker count.", call. = FALSE)
  }
  # Use exact names for the Julia payload and the earlier short bridge names.
  column <- function(field, alias = NULL, lower = -Inf, upper = Inf) {
    x <- raw[[field]]
    if (is.null(x) && !is.null(alias)) {
      x <- raw[[alias]]
    }
    if (!is.numeric(x) || length(x) != n || !is.null(dim(x)) || any(!is.finite(x))) {
      stop("GWAS ", field, " needs one finite value per marker.", call. = FALSE)
    }
    if (any(x < lower | x > upper)) {
      stop("GWAS ", field, " contains out-of-range marker values.", call. = FALSE)
    }
    as.numeric(x)
  }
  se <- column("standard_errors")
  if (any(se <= 0)) {
    stop("GWAS standard_errors must be positive for every marker.", call. = FALSE)
  }
  out <- data.frame(
    marker = ids,
    effect = column("effects"),
    se = se,
    z = column("z_scores"),
    chisq = column("chisq", lower = 0),
    p_value = column("p_values", lower = 0, upper = 1),
    bonferroni_p = column("bonferroni_p_values", "bonferroni", 0, 1),
    bh_qvalue = column("bh_q_values", "bh", 0, 1),
    lod = column("lod_scores", "lod", lower = 0),
    stringsAsFactors = FALSE
  )
  calibration <- hs_validate_gwas_calibration_metadata(
    raw[["calibration"]],
    scan_method = method
  )
  add_one <- identical(calibration$calibration_method, "permutation_addone")
  has_p <- !is.null(raw[["genome_wide_p_values"]])
  if (add_one != has_p || (has_p && method != "single")) {
    stop(
      "GWAS genome-wide p-values require matching single-marker add-one calibration.",
      call. = FALSE
    )
  }
  if (has_p) {
    out$genome_wide_p <- column(
      "genome_wide_p_values", lower = 1 / (1 + calibration$n_replicates), upper = 1
    )
  }
  class(out) <- c("hs_gwas", "data.frame")
  attr(out, "scan_method") <- method
  if (!is.null(calibration)) {
    attr(out, "calibration") <- calibration
  }
  out
}

hs_gwas_calibration_required_fields <- function() {
  c(
    "calibration_method",
    "threshold_scale",
    "threshold",
    "alpha",
    "empirical_type1",
    "marker_panel_mode",
    "scan_method",
    "n_replicates",
    "seed",
    "engine",
    "package_version"
  )
}

hs_validate_gwas_calibration_metadata <- function(
  calibration,
  scan_method = "mixed"
) {
  if (is.null(calibration)) {
    return(NULL)
  }
  if (!is.list(calibration)) {
    stop("GWAS calibration metadata must be a named list.", call. = FALSE)
  }
  missing <- setdiff(
    hs_gwas_calibration_required_fields(),
    names(calibration)
  )
  if (length(missing) > 0L) {
    stop(
      "GWAS calibration metadata is incomplete; missing field",
      if (length(missing) == 1L) " " else "s ",
      "`",
      paste(missing, collapse = "`, `"),
      "`.",
      call. = FALSE
    )
  }

  method <- hs_scalar_character(calibration$calibration_method)
  if (is.na(method) || !nzchar(method) || identical(method, "none")) {
    stop(
      "GWAS calibration metadata must name an activated calibration method ",
      "other than `none`.",
      call. = FALSE
    )
  }

  scale <- hs_scalar_character(calibration$threshold_scale)
  if (!scale %in% c("p_value", "lod")) {
    stop(
      "GWAS calibration `threshold_scale` must be `p_value` or `lod`.",
      call. = FALSE
    )
  }

  threshold <- hs_scalar_numeric(calibration$threshold)
  if (!is.finite(threshold) || threshold <= 0) {
    stop(
      "GWAS calibration `threshold` must be positive and finite.",
      call. = FALSE
    )
  }
  if (identical(scale, "p_value") && threshold > 1) {
    stop(
      "GWAS calibration p-value thresholds must be between 0 and 1.",
      call. = FALSE
    )
  }

  alpha <- hs_scalar_numeric(calibration$alpha)
  empirical_type1 <- hs_scalar_numeric(calibration$empirical_type1)
  if (!is.finite(alpha) || alpha <= 0 || alpha >= 1) {
    stop("GWAS calibration `alpha` must be between 0 and 1.", call. = FALSE)
  }
  # The per-dataset permutation rule (`permutation_addone`) has no per-call empirical
  # type-I: its validity is by construction (the add-one permutation p is a valid exact
  # test) and is established externally by a validation gate, named in
  # `validation_reference`. For that method `empirical_type1` may be NA; for any other
  # (e.g. fixed-panel-simulation) calibration it must be a measured value in [0, 1].
  if (identical(method, "permutation_addone")) {
    if (
      !is.na(empirical_type1) &&
        (empirical_type1 < 0 || empirical_type1 > 1)
    ) {
      stop(
        "GWAS calibration `empirical_type1` must be NA or between 0 and 1 for ",
        "the `permutation_addone` method.",
        call. = FALSE
      )
    }
    validation_reference <- hs_scalar_character(
      calibration$validation_reference
    )
    if (is.na(validation_reference) || !nzchar(validation_reference)) {
      stop(
        "GWAS calibration method `permutation_addone` requires a non-empty ",
        "`validation_reference` (the external type-I-control evidence), because ",
        "the per-dataset permutation rule has no per-call empirical type-I.",
        call. = FALSE
      )
    }
  } else if (
    !is.finite(empirical_type1) ||
      empirical_type1 < 0 ||
      empirical_type1 > 1
  ) {
    stop(
      "GWAS calibration `empirical_type1` must be between 0 and 1.",
      call. = FALSE
    )
  }

  panel_mode <- hs_scalar_character(calibration$marker_panel_mode)
  if (!panel_mode %in% c("fixed", "fresh", "realistic_ld", "real_panel")) {
    stop(
      "GWAS calibration `marker_panel_mode` must be one of `fixed`, `fresh`, ",
      "`realistic_ld`, or `real_panel`.",
      call. = FALSE
    )
  }

  payload_method <- hs_scalar_character(calibration$scan_method)
  if (!identical(payload_method, scan_method)) {
    stop(
      "GWAS calibration `scan_method` must match the scan result method (`",
      scan_method,
      "`).",
      call. = FALSE
    )
  }

  n_replicates <- hs_scalar_numeric(calibration$n_replicates)
  if (
    !is.finite(n_replicates) ||
      n_replicates < 1 ||
      n_replicates != as.integer(n_replicates)
  ) {
    stop(
      "GWAS calibration `n_replicates` must be a positive whole number.",
      call. = FALSE
    )
  }

  seed <- calibration$seed
  if (length(seed) < 1L || any(is.na(seed))) {
    stop(
      "GWAS calibration `seed` must contain at least one non-missing value.",
      call. = FALSE
    )
  }

  engine <- hs_scalar_character(calibration$engine)
  package_version <- hs_scalar_character(calibration$package_version)
  if (is.na(engine) || !nzchar(engine)) {
    stop("GWAS calibration `engine` must be a non-empty string.", call. = FALSE)
  }
  if (is.na(package_version) || !nzchar(package_version)) {
    stop(
      "GWAS calibration `package_version` must be a non-empty string.",
      call. = FALSE
    )
  }

  list(
    calibration_method = method,
    threshold_scale = scale,
    threshold = threshold,
    alpha = alpha,
    empirical_type1 = empirical_type1,
    marker_panel_mode = panel_mode,
    scan_method = payload_method,
    n_replicates = as.integer(n_replicates),
    seed = seed,
    engine = engine,
    package_version = package_version,
    validation_reference = hs_scalar_character(
      calibration$validation_reference %||% NA_character_
    )
  )
}

hs_scalar_character <- function(x) {
  if (length(x) != 1L) {
    return(NA_character_)
  }
  as.character(x)
}

hs_scalar_numeric <- function(x) {
  if (length(x) != 1L) {
    return(NA_real_)
  }
  as.numeric(x)
}

#' @export
print.hs_gwas <- function(x, ...) {
  method <- attr(x, "scan_method") %||% "mixed"
  if (identical(method, "single")) {
    cat(
      "<hs_gwas> dense single-marker (OLS) scan -- relatedness-UNcorrected\n"
    )
    cat(
      "  EXPERIMENTAL: no pedigree/relatedness correction (a naive contrast to\n"
    )
    cat(
      "  the relatedness-corrected `method = \"mixed\"` scan).\n"
    )
    if ("genome_wide_p" %in% names(x)) {
      cal <- attr(x, "calibration")
      cat(
        "  The `genome_wide_p` column IS genome-wide calibrated for unrelated\n"
      )
      cat(
        "  animals with one record each, as far as the pedigree shows. Relatives\n"
      )
      cat(
        "  missing from the pedigree are not detected. It is the exact per-dataset\n"
      )
      cat(
        "  add-one permutation p (HSquared.jl `genome_wide_marker_scan`,\n"
      )
      cat(sprintf(
        "  %s, type-I-control validated).\n",
        cal$calibration_method %||% "permutation_addone"
      ))
      cat(sprintf(
        "  Significant when genome_wide_p <= %.2g.\n",
        cal$alpha %||% 0.05
      ))
      cat(
        "  The nominal `p_value`/`bonferroni_p`/`bh_qvalue` columns remain NOT\n"
      )
      cat("  genome-wide calibrated.\n")
    } else {
      cat(
        "  p-values are NOT genome-wide calibrated (nominal Wald + Bonferroni/BH\n"
      )
      cat(
        "  only). Pass `genome_wide = TRUE` for a calibrated `genome_wide_p`\n"
      )
      cat(
        "  column, for unrelated animals with one record each. Do not report\n"
      )
      cat(
        "  genome-wide significance from the nominal p's.\n"
      )
    }
    out <- x
    class(out) <- "data.frame"
    attr(out, "scan_method") <- NULL
    print(utils::head(out, ...), row.names = FALSE)
    return(invisible(x))
  }
  if (identical(method, "loco")) {
    cat(
      "<hs_gwas> dense leave-one-group-out (LOCO) genomic marker scan\n"
    )
    cat(
      "  EXPERIMENTAL: each marker is corrected by a genomic relationship built\n"
    )
    cat(
      "  from the OTHER marker groups. Variance components are reused from the\n"
    )
    cat(
      "  pedigree fit while the LOCO relationship is genomic (a scale mismatch),\n"
    )
    cat(
      "  so the effect/SE scale is not a calibrated genomic-VC quantity (use the\n"
    )
    cat(
      "  relative ranking, not the magnitudes). p-values are NOT genome-wide\n"
    )
    cat(
      "  calibrated (nominal Wald + Bonferroni/BH; Julia fixed-panel smoke is\n"
    )
    cat(
      "  banked, but no R significance threshold is activated).\n"
    )
    cat("  Do not report genome-wide significance from these.\n")
    out <- x
    class(out) <- "data.frame"
    attr(out, "scan_method") <- NULL
    print(utils::head(out, ...), row.names = FALSE)
    return(invisible(x))
  }
  cat("<hs_gwas> dense supplied-variance relatedness-corrected marker scan\n")
  cat(
    "  EXPERIMENTAL: p-values are NOT genome-wide calibrated. They are nominal\n"
  )
  cat(
    "  Wald p-values + Bonferroni/BH over the supplied markers only (one whole-\n"
  )
  cat(
    "  pedigree correction; no R threshold activation, no permutation, no\n"
  )
  cat(
    "  external comparator; Julia fixed-panel smoke banked in PR #134).\n"
  )
  cat(
    "  `method = \"single\"`/`\"loco\"` give the relatedness-\n"
  )
  cat(
    "  uncorrected and leave-one-group-out variants. Do not report genome-wide\n"
  )
  cat("  significance from these.\n")
  out <- x
  class(out) <- "data.frame"
  print(utils::head(out, ...), row.names = FALSE)
  invisible(x)
}
