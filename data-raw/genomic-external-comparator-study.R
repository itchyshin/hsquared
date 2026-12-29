# From the repo root, run Rscript data-raw/genomic-external-comparator-study.R
# for the full study, or add --rrblup for the deterministic comparison alone.
# HSQUARED_GENOMIC_FIXTURE can point to a fresh Julia generate.jl output.
# See docs/dev-log/comparator-runs/2026-06-22-genomic-external-comparator-runbook.md.
source("inst/tools/genomic_comparator.R")
args <- commandArgs(trailingOnly = TRUE)
if (length(args) && !identical(args, "--rrblup")) {
  stop("Run without arguments or use --rrblup.", call. = FALSE)
}
dir <- Sys.getenv(
  "HSQUARED_GENOMIC_FIXTURE",
  "tests/testthat/fixtures/genomic_gblup_snpblup_target"
)
x <- genomic_target(dir)
ref <- genomic_reference(x)
rr <- genomic_rrblup(x)

cat(R.version.string, "\n")
cat("rrBLUP", as.character(utils::packageVersion("rrBLUP")), "\n")
cat("Julia fixture:", dir, "\n")
cat("Supplied genomic and residual variances:", x$sigma_g2, x$sigma_e2, "\n")
cat("VanRaden scale:", x$k, "\n")
cat("rrBLUP uses six extra rows for allele counts only, then fits four animals.\n")
cat("Constrained residual / random variance ratios (overall scale estimated):\n")
print(rr$ratios)
cat("Maximum absolute errors against Julia and between prediction routes:\n")
print(cbind(Henderson_and_QR = ref$errors, rrBLUP = rr$errors))
cat("rrBLUP intercept:", format(rr$beta, digits = 15), "\n")
print(cbind(GBLUP = rr$gblup, SNP_BLUP = rr$snp_blup))
print(rr$effects)

if (!length(args)) {
  # Retain the original sample-frequency, free REML and Bayesian comparisons.
  # These use different inputs or estimands from the checks above.
  for (pkg in c("AGHmatrix", "BGLR")) {
    cat(pkg, as.character(utils::packageVersion(pkg)), "\n")
  }
  cat("\nAGHmatrix with sample allele frequencies\n")
  G_agh <- AGHmatrix::Gmatrix(SNPmatrix = x$M, method = "VanRaden", ploidy = 2)
  p <- colMeans(x$M) / 2
  W <- sweep(x$M, 2, 2 * p, "-")
  G_sample <- tcrossprod(W) / (2 * sum(p * (1 - p)))
  cat("Sample frequencies:", p, "\n")
  cat("Maximum difference at matched sample frequencies:",
      genomic_error("AGHmatrix", G_agh, G_sample, 1e-10), "\n")
  cat("Maximum difference from the supplied-frequency G:", max(abs(G_agh - x$G)), "\n")

  cat("\nUnconstrained rrBLUP REML (agreement only)\n")
  fit_g <- rrBLUP::mixed.solve(y = x$y, K = tcrossprod(x$W) / x$k)
  fit_m <- rrBLUP::mixed.solve(y = x$y, Z = x$W)
  g <- fit_g$u[names(x$y)]
  a <- fit_m$u[colnames(x$W)]
  cat("GBLUP Vu, Ve and Ve/Vu:", fit_g$Vu, fit_g$Ve, fit_g$Ve / fit_g$Vu, "\n")
  cat("SNP-BLUP Vu, Ve and Ve/Vu:", fit_m$Vu, fit_m$Ve, fit_m$Ve / fit_m$Vu, "\n")
  cat("Maximum difference between routes:", max(abs(g - drop(x$W %*% a))), "\n")
  cat("GBLUP correlation with Julia:", stats::cor(g, x$gblup), "\n")
  cat("Marker effect correlation with Julia:", stats::cor(a, x$effects), "\n")

  cat("\nBGLR Bayesian GBLUP (agreement only)\n")
  set.seed(20260622)
  fm <- BGLR::BGLR(
    y = x$y,
    ETA = list(list(K = tcrossprod(x$W) / x$k, model = "RKHS")),
    nIter = 12000, burnIn = 2000, verbose = FALSE,
    saveAt = tempfile("bglr_")
  )
  cat("Posterior mean correlation with Julia:",
      stats::cor(fm$ETA[[1]]$u, x$gblup), "\n")
}
