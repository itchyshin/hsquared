# Issue #399. Run from the repo root with HSQUARED_JULIA_PROJECT set.
# OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1 Rscript tools/compare-genomic-spectral.R
# The saved gene-drop panel needs no simulation. Time from formula to fit in
# each arm. The comparison itself and reading the panel are outside the timers.
suppressPackageStartupMessages(pkgload::load_all(".", helpers = FALSE, quiet = TRUE))
s <- readRDS("dev-test/genomic-sim/sim-seed1.rds")
dat <- s$pheno
M <- s$markers[dat$id, , drop = FALSE]

compare <- function(method, run) {
  pair <- hs_genomic_spectral_study(
    y ~ sex + genomic(1 | id, markers = M), dat,
    hs_control(engine = "julia", engine_control = list(target = "genomic"),
               se_method = method)
  )
  cat(method, run, pair$status, "seconds", format(pair$seconds, digits = 5), "\n")
  if (pair$status != "matched") {
    stop("Spectral comparison stopped at ", pair$status, " ",
         paste(c(pair$mismatches, pair$errors), collapse = ", "), call. = FALSE)
  }
  a <- pair$reference$result
  b <- pair$spectral$result
  cat(sprintf(
    paste0("max |delta| components %.3g, logLik %.3g, predictions %.3g, ",
           "EBVs %.3g, profile ratio %.3g, optimizer ratio %.3g, ",
           "ratio SE %.3g (%.8f vs %.8f)\n"),
    max(abs(a$variance_components$estimate - b$variance_components$estimate)),
    abs(a$loglik - b$loglik), max(abs(a$predictions$.fitted - b$predictions$.fitted)),
    max(abs(a$breeding_values$value - b$breeding_values$value)),
    abs(a$heritability$estimate - b$heritability$estimate),
    abs(a$heritability$numerical_estimate - b$heritability$numerical_estimate),
    abs(a$heritability_se - b$heritability_se), a$heritability_se, b$heritability_se
  ))
  pair$seconds
}

invisible(compare("ai", "warmup"))
cat("Julia", JuliaCall::julia_eval("string(VERSION)"),
    "threads", JuliaCall::julia_eval("Threads.nthreads()"),
    "BLAS threads", JuliaCall::julia_eval("HSquared.LinearAlgebra.BLAS.get_num_threads()"),
    "animals", nrow(dat), "markers", ncol(M), "\n")
times <- vapply(seq_len(3), function(i) compare("ai", i), numeric(2))
cat("Warm medians (s), public then spectral:", apply(times, 1, stats::median), "\n")
invisible(compare("observed", "check"))
