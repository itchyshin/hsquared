# hsquared#399: stage timings of the genomic route on the seed-1 panel, with the
# spectral solver beside the current boundary-certified fit.
#   Rscript dev-test/genomic-sim/profile-spectral-399.R
Sys.setenv(
  HSQUARED_JULIA_PROJECT = normalizePath("../../Julia/HSquared.jl"),
  PATH = paste(path.expand("~/.juliaup/bin"), Sys.getenv("PATH"), sep = ":")
)
suppressPackageStartupMessages(devtools::load_all(quiet = TRUE))
library(JuliaCall)
s <- readRDS("dev-test/genomic-sim/sim-seed1.rds")
d <- s$pheno; M <- s$markers[d$id, ]
med <- function(l, e, reps = 3) {
  e <- substitute(e); env <- parent.frame()
  t <- vapply(seq_len(reps), function(i) system.time(eval(e, env))[[3]], 0)
  cat(sprintf("%-58s median %7.2f s  (%s)\n", l, median(t),
              paste(sprintf("%.2f", t), collapse = ", ")))
}
f <- function(se = "ai") hsquared(y ~ sex + genomic(1 | id, markers = M), data = d,
  family = gaussian(), REML = TRUE,
  control = hs_control(engine = "julia", se_method = se,
                       engine_control = list(target = "genomic")))
t0 <- system.time(fit <- f())[[3]]
cat(sprintf("hsquared() cold call (Julia start + JIT): %.2f s\n", t0))
cat("Threads:", julia_eval("Threads.nthreads()"), " BLAS:", julia_eval("BLAS.get_num_threads()"),
    " n =", nrow(d), " markers =", ncol(M), "\n")
med("R: hsquared() whole call, warm, se_method = ai", fit <- f())
print(variance_components(fit)); print(heritability(fit))
print(try(heritability_standard_error(fit)))
cat("status:", fit$result$genomic_boundary$status, " loglik:",
    format(fit$result$loglik %||% fit$result$diagnostics$loglik, digits = 15), "\n")

# R-side work before Julia is reached
med("R: model_spec/validation only (engine = validate)",
    suppressMessages(hsquared(y ~ sex + genomic(1 | id, markers = M), data = d,
      family = gaussian(), REML = TRUE, control = hs_control(engine = "validate"))))

X <- model.matrix(~ sex, d)
julia_command("using LinearAlgebra, SparseArrays")
med("bridge: julia_assign markers (2000 x 10000)", julia_assign("g_M", M))
julia_assign("g_y", d$y); julia_assign("g_X", X); julia_assign("g_ids", d$id)
med("Julia: G/K/Q construction", julia_command("g_con = HSquared._genomic_activation_construction(g_M, g_ids);"))
julia_command("g_Q = sparse(g_con.Q); g_Z = sparse(1.0I, length(g_y), length(g_y)); g_spec = HSquared.animal_model_spec(g_y, g_X, g_Z, g_Q; ids = g_ids, method = :REML);")
med("Julia: boundary-certified fit (current R route)",
    julia_command("g_b = HSquared._fit_ai_reml_genomic_boundary(g_spec; provenance = g_con.provenance, kernel = g_con.K);"))
med("Julia: plain fit_ai_reml (dense)", julia_command("g_fit = HSquared.fit_ai_reml(g_spec);"))
med("Julia: spectral fit (_fit_genomic_spectral_reml)",
    julia_command("g_sp = HSquared._fit_genomic_spectral_reml(g_spec);"))
cat("spectral returned a fit:", julia_eval("g_sp !== nothing"), "\n")
cat("boundary status:", julia_eval("String(g_b.boundary.status)"), "\n")
cat(sprintf("Va  boundary %.10f  spectral %.10f\nVe  boundary %.10f  spectral %.10f\n",
    julia_eval("g_b.fit.variance_components.sigma_a2"), julia_eval("g_sp.variance_components.sigma_a2"),
    julia_eval("g_b.fit.variance_components.sigma_e2"), julia_eval("g_sp.variance_components.sigma_e2")))
cat("loglik diff (boundary - spectral):",
    julia_eval("g_b.fit.likelihood.loglik - g_sp.likelihood.loglik"), "\n")
med("Julia: result_payload on boundary fit", julia_command("g_r1 = HSquared.result_payload(g_b.fit);"))
med("Julia: result_payload on spectral fit", julia_command("g_r2 = HSquared.result_payload(g_sp);"))
med("Julia: variance_component_standard_errors (boundary fit)",
    julia_command("HSquared.variance_component_standard_errors(g_b.fit);"))
med("Julia: variance_component_standard_errors (spectral fit)",
    julia_command("HSquared.variance_component_standard_errors(g_sp);"))
