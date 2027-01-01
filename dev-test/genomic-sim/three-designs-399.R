# Three spectral designs for hsquared#399 on one host, one data set.
# Run from a worktree of hsquared `claude/spectral-genomic-bridge-399`:
#   HSQ_ENGINE=<HSquared.jl worktree with #548 and #531 merged> HSQ_DATA=<sim-seed1.rds> Rscript time3-engine.R
Sys.setenv(
  HSQUARED_JULIA_PROJECT = Sys.getenv("HSQ_ENGINE"),
  PATH = paste(path.expand("~/.juliaup/bin"), Sys.getenv("PATH"), sep = ":")
)
suppressPackageStartupMessages(devtools::load_all(quiet = TRUE))
library(JuliaCall)
s <- readRDS(Sys.getenv("HSQ_DATA"))
d <- s$pheno; M <- s$markers[d$id, ]
reps <- 5L
med <- function(label, e) {
  e <- substitute(e); env <- parent.frame()
  t <- vapply(seq_len(reps), function(i) system.time(eval(e, env))[[3]], 0)
  cat(sprintf("%-62s median %6.2f s  (%s)\n", label, median(t),
              paste(sprintf("%.2f", t), collapse = ", ")))
  invisible(median(t))
}
fit_one <- function(solver, se = "ai") {
  old <- options(hsquared.genomic_solver = solver); on.exit(options(old))
  hsquared(y ~ sex + genomic(1 | id, markers = M), data = d, family = gaussian(),
    REML = TRUE, control = hs_control(engine = "julia", se_method = se,
      engine_control = list(target = "genomic")))
}
invisible(fit_one("ai_reml")); invisible(fit_one("spectral"))  # start + JIT
cat("Threads:", julia_eval("Threads.nthreads()"), " BLAS:", julia_eval("BLAS.get_num_threads()"),
    " n =", nrow(d), " markers =", ncol(M), " reps =", reps, "\n\n== whole R hsquared() call\n")
med("default route (AI-REML + profile cross-check)", fit_one("ai_reml"))
med("switch: solver = :spectral in the wrapper (#548/#439)", fit_one("spectral"))

X <- model.matrix(~ sex, d)
julia_command("using LinearAlgebra, SparseArrays")
julia_assign("g_M", M); julia_assign("g_y", d$y); julia_assign("g_X", X); julia_assign("g_ids", d$id)
julia_command("g_con = HSquared._genomic_activation_construction(g_M, g_ids); g_Q = sparse(g_con.Q); g_K = Matrix(g_con.K); g_Z = sparse(1.0I, length(g_y), length(g_y)); g_spec = HSquared.animal_model_spec(g_y, g_X, g_Z, g_Q; ids = g_ids, method = :REML);")
jl <- function(code) julia_command(paste0(code, ";"))
# JIT every path once
jl("w_ai = HSquared._fit_ai_reml_genomic_boundary(g_spec; provenance = g_con.provenance, kernel = g_con.K)")
jl("w_sp = HSquared._fit_ai_reml_genomic_boundary(g_spec; provenance = g_con.provenance, kernel = g_con.K, solver = :spectral)")
jl("s453 = HSquared._fit_genomic_spectral_reml(g_spec)")
jl("s531 = HSquared.fit_genomic_spectral_reml(g_y, g_X, g_K)")
jl("s531o = HSquared.fit_genomic_spectral_reml(g_y, g_X, g_K; information = :observed)")

cat("\n== fit stage only, in Julia\n")
med("wrapper, default (AI-REML + profile)",
    jl("w_ai = HSquared._fit_ai_reml_genomic_boundary(g_spec; provenance = g_con.provenance, kernel = g_con.K)"))
med("wrapper, solver = :spectral (#548)",
    jl("w_sp = HSquared._fit_ai_reml_genomic_boundary(g_spec; provenance = g_con.provenance, kernel = g_con.K, solver = :spectral)"))
med("existing _fit_genomic_spectral_reml (#453, no checks)",
    jl("s453 = HSquared._fit_genomic_spectral_reml(g_spec)"))
med("#531 fit_genomic_spectral_reml(y, X, K) incl. SEs and BLUPs",
    jl("s531 = HSquared.fit_genomic_spectral_reml(g_y, g_X, g_K)"))
med("#421 candidate = precheck + profile + #453 + checks (emulated)",
    jl("begin c = HSquared._genomic_boundary_precheck(g_spec, g_con.provenance, g_con.K); p = HSquared._genomic_boundary_profile(g_spec, c); f = HSquared._fit_genomic_spectral_reml(g_spec); a = f.variance_components.sigma_a2; e = f.variance_components.sigma_e2; HSquared.sparse_reml_loglik(g_spec, a, e); HSquared._genomic_fd_log_gradient_norm(g_spec, a, e) end"))

cat("\n== pieces of the wrapper's spectral path\n")
med("precheck (Cholesky of Q, Q*K check, fingerprints)",
    jl("g_pre = HSquared._genomic_boundary_precheck(g_spec, g_con.provenance, g_con.K)"))
med("profile (K = Q \\ I, eigen, grid, Brent, endpoint derivatives)",
    jl("g_prof = HSquared._genomic_boundary_profile(g_spec, g_pre)"))
med("finite-difference gradient check (4 dense likelihoods)",
    jl("HSquared._genomic_fd_log_gradient_norm(g_spec, w_sp.fit.variance_components.sigma_a2, w_sp.fit.variance_components.sigma_e2)"))
med("one sparse_reml_loglik evaluation",
    jl("HSquared.sparse_reml_loglik(g_spec, w_sp.fit.variance_components.sigma_a2, w_sp.fit.variance_components.sigma_e2)"))
med("#531 contrasts (QR + eigen) plus analytic score at the optimum",
    jl("begin c531 = HSquared._genomic_contrasts(g_y, g_X, g_Z, g_K); HSquared._genomic_spectral_reml_at(c531, s531.variance_components.sigma_a2, s531.variance_components.sigma_e2) end"))

cat("\n== post-fit, per design\n")
med("result_payload (PEV, reliabilities) on the wrapper fit", jl("HSquared.result_payload(w_sp.fit)"))
med("variance_component_standard_errors on the wrapper fit",
    jl("HSquared.variance_component_standard_errors(w_sp.fit)"))

cat("\n== agreement with the default wrapper fit\n")
g <- function(x) julia_eval(x)
ref <- c(va = g("w_ai.fit.variance_components.sigma_a2"), ve = g("w_ai.fit.variance_components.sigma_e2"),
         ll = g("w_ai.fit.likelihood.loglik"))
show <- function(label, va, ve, ll) cat(sprintf("%-28s |dVa| %.2e  |dVe| %.2e  |dloglik| %.2e\n",
  label, abs(g(va) - ref[["va"]]), abs(g(ve) - ref[["ve"]]), abs(g(ll) - ref[["ll"]])))
show("switch (#548)", "w_sp.fit.variance_components.sigma_a2", "w_sp.fit.variance_components.sigma_e2", "w_sp.fit.likelihood.loglik")
show("#453 solver", "s453.variance_components.sigma_a2", "s453.variance_components.sigma_e2", "s453.likelihood.loglik")
show("#531 solver", "s531.variance_components.sigma_a2", "s531.variance_components.sigma_e2", "s531.loglik")
se_ref <- g("collect(HSquared.variance_component_standard_errors(w_ai.fit))")
se_ref_o <- g("collect(HSquared.variance_component_standard_errors(w_ai.fit; information = :observed))")
cat(sprintf("SE(Va), SE(Ve), AI:       wrapper %.8f %.8f | #531 %.8f %.8f\n", se_ref[1], se_ref[2],
    g("s531.standard_errors.sigma_a2"), g("s531.standard_errors.sigma_e2")))
cat(sprintf("SE(Va), SE(Ve), observed: wrapper %.8f %.8f | #531 %.8f %.8f\n", se_ref_o[1], se_ref_o[2],
    g("s531o.standard_errors.sigma_a2"), g("s531o.standard_errors.sigma_e2")))
cat(sprintf("SE(h2) #531: AI %.8f  observed %.8f\n", g("s531.standard_errors.h2"), g("s531o.standard_errors.h2")))
cat("max |BLUP diff| #531 vs wrapper:", g("maximum(abs.(s531.breeding_values .- HSquared.breeding_values(w_ai.fit).values))"), "\n")
cat("#531 status:", g("s531.optimizer_status"), " converged:", g("s531.converged"), "\n")
