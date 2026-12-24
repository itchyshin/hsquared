# A scan of one marker. Julia receives a length-one character vector as a plain
# string, so the name must be put back into a list before the engine reads it.

one_marker_fit <- function() {
  set.seed(1)
  n <- 24L
  hsquared:::hs_new_fit(
    spec = list(
      method = "REML",
      family = list(family = "gaussian", link = "identity"),
      target = "ai_reml"
    ),
    payload = list(
      y = as.numeric(stats::rnorm(n)),
      X = matrix(1, n, 1),
      Z = methods::as(methods::as(diag(n), "CsparseMatrix"), "generalMatrix"),
      pedigree = list(
        id = paste0("a", seq_len(n)),
        sire = rep(NA_character_, n),
        dam = rep(NA_character_, n)
      )
    ),
    result = list(
      variance_components = data.frame(
        component = c("animal", "residual"),
        estimate = c(0.5, 0.5),
        stringsAsFactors = FALSE
      )
    )
  )
}

two_markers <- function() {
  set.seed(2)
  M <- matrix(as.numeric(stats::rbinom(48L, 2, 0.4)), 24L, 2L)
  dimnames(M) <- list(paste0("a", 1:24), c("snp_first", "snp_second"))
  M
}

skip_one_marker_live <- function() {
  hs_skip_live_julia()
  testthat::skip_if_not(
    hsquared:::hs_julia_bridge_available(),
    "JuliaCall, Julia, and local HSquared.jl are required for the live gwas scan."
  )
}

# columns that do not depend on how many markers were scanned
per_marker <- c("marker", "effect", "se", "z", "chisq", "p_value", "lod")

test_that("one marker gives the same row as in a scan of two [live]", {
  skip_one_marker_live()
  fit <- one_marker_fit()
  M <- two_markers()
  for (method in c("single", "mixed")) {
    both <- as.data.frame(gwas(fit, M, method = method))
    one <- as.data.frame(gwas(fit, M[, 1L, drop = FALSE], method = method))
    expect_identical(one$marker, "snp_first", info = method)
    expect_equal(one[per_marker], both[1L, per_marker],
      tolerance = 1e-12, ignore_attr = TRUE, info = method
    )
    # nothing to correct for with one marker
    expect_equal(one$bonferroni_p, one$p_value, info = method)
    expect_equal(one$bh_qvalue, one$p_value, info = method)
  }
})

test_that("genome_wide = TRUE accepts one marker [live]", {
  skip_one_marker_live()
  fit <- one_marker_fit()
  M <- two_markers()[, 1L, drop = FALSE]
  plain <- as.data.frame(gwas(fit, M, method = "single"))
  gw <- as.data.frame(
    gwas(fit, M, method = "single", genome_wide = TRUE, n_permutations = 19L)
  )
  expect_identical(gw$marker, "snp_first")
  expect_equal(gw[per_marker], plain[per_marker], ignore_attr = TRUE)
  # an add-one permutation p-value from 19 permutations
  expect_true(any(abs(gw$genome_wide_p - (1:20) / 20) < 1e-12))
})

test_that("a single marker name given by the user is kept whole [live]", {
  skip_one_marker_live()
  out <- gwas(one_marker_fit(), two_markers()[, 1L, drop = FALSE],
    method = "single", marker_ids = "chosen_name"
  )
  expect_identical(as.data.frame(out)$marker, "chosen_name")
})
