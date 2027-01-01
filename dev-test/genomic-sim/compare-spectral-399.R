# hsquared#399 prototype: the current genomic route against the spectral switch
# (`options(hsquared.genomic_solver = "spectral")`), same data, same call.
#   Rscript dev-test/genomic-sim/compare-spectral-399.R
# Needs the twin on a branch whose boundary wrapper accepts `solver = :spectral`.
Sys.setenv(
  HSQUARED_JULIA_PROJECT = normalizePath("../../Julia/HSquared.jl"),
  PATH = paste(path.expand("~/.juliaup/bin"), Sys.getenv("PATH"), sep = ":")
)
suppressPackageStartupMessages(devtools::load_all(quiet = TRUE))
s <- readRDS("dev-test/genomic-sim/sim-seed1.rds")
d <- s$pheno
M <- s$markers[d$id, ]

fit_one <- function(solver, data, markers, se = "ai") {
  old <- options(hsquared.genomic_solver = solver)
  on.exit(options(old))
  suppressWarnings(hsquared(
    y ~ sex + genomic(1 | id, markers = markers),
    data = data, family = gaussian(), REML = TRUE,
    control = hs_control(engine = "julia", se_method = se,
                         engine_control = list(target = "genomic"))
  ))
}
num <- function(x) if (is.null(x)) NA_real_ else as.numeric(unlist(x))
maxdiff <- function(a, b) {
  a <- num(a); b <- num(b)
  if (length(a) != length(b)) return(Inf)
  if (!length(a)) return(0)
  max(abs(a - b))
}
summarise <- function(f) {
  r <- f$result
  list(
    status = r$genomic_boundary$status, reason = r$genomic_boundary$reason,
    converged = r$diagnostics$converged,
    vc_label = r$diagnostics$variance_components,
    vc = r$variance_components$estimate, h2 = r$heritability$estimate,
    loglik = r$loglik %||% r$diagnostics$loglik,
    vc_se = r$variance_component_se$se,
    h2_se = tryCatch(heritability_standard_error(f)$se, error = function(e) NA_real_),
    fixed = r$fixed_effects,
    ebv = tryCatch(breeding_values(f)$value, error = function(e) NULL),
    fitted = tryCatch(as.numeric(fitted(f)), error = function(e) NULL),
    boundary = unlist(r$genomic_boundary[c("profile_ratio", "numerical_ratio",
      "profile_loglik", "lower_derivative_per_observation",
      "upper_derivative_per_observation")])
  )
}
compare <- function(label, data, markers, se = "ai") {
  a <- summarise(fit_one("ai_reml", data, markers, se))
  b <- summarise(fit_one("spectral", data, markers, se))
  cat(sprintf("\n== %s (n = %d, se_method = %s)\n", label, nrow(data), se))
  cat(sprintf("  current : status %-18s reason %-26s converged %s  %s\n",
              a$status, a$reason, a$converged, a$vc_label))
  cat(sprintf("  spectral: status %-18s reason %-26s converged %s  %s\n",
              b$status, b$reason, b$converged, b$vc_label))
  cat(sprintf("  h2 %.8f vs %.8f | h2 SE %.8f vs %.8f\n", a$h2[1], b$h2[1], a$h2_se[1], b$h2_se[1]))
  for (k in c("vc", "h2", "loglik", "vc_se", "h2_se", "fixed", "ebv", "fitted", "boundary")) {
    cat(sprintf("  max |diff| %-9s %.3e\n", k, maxdiff(a[[k]], b[[k]])))
  }
  invisible(list(current = a, spectral = b))
}

invisible(fit_one("ai_reml", d[1:200, ], M[1:200, ]))  # Julia start + JIT
invisible(fit_one("spectral", d[1:200, ], M[1:200, ]))

compare("seed-1 panel, full", d, M, "ai")
compare("seed-1 panel, full", d, M, "observed")
sub <- 1:500
compare("first 500 animals", d[sub, ], M[sub, ])
set.seed(399)
null <- d[sub, ]
for (i in 1:6) {
  null$y <- rnorm(nrow(null))
  compare(sprintf("pure-noise phenotype %d", i), null, M[sub, ])
}
herit <- d[sub, ]
g <- as.numeric(scale(M[sub, ] %*% rnorm(ncol(M))))
herit$y <- g + rnorm(nrow(herit), sd = 0.02)
compare("near-1 heritability phenotype", herit, M[sub, ])

cat("\n== whole-call timing, full panel, warm, three runs each\n")
for (solver in c("ai_reml", "spectral")) {
  t <- vapply(1:3, function(i) system.time(fit_one(solver, d, M))[[3]], 0)
  cat(sprintf("  %-8s median %6.2f s  (%s)\n", solver, median(t),
              paste(sprintf("%.2f", t), collapse = ", ")))
}
cat("Threads:", JuliaCall::julia_eval("Threads.nthreads()"),
    " BLAS:", JuliaCall::julia_eval("BLAS.get_num_threads()"), "\n")
