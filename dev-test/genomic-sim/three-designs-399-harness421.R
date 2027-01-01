# hsquared#421's own harness, run from a worktree of that branch.
Sys.setenv(
  HSQUARED_JULIA_PROJECT = Sys.getenv("HSQ_ENGINE"),
  PATH = paste(path.expand("~/.juliaup/bin"), Sys.getenv("PATH"), sep = ":")
)
suppressPackageStartupMessages(devtools::load_all(quiet = TRUE))
s <- readRDS(Sys.getenv("HSQ_DATA"))
d <- s$pheno; M <- s$markers[d$id, ]
ctl <- hs_control(engine = "julia", engine_control = list(target = "genomic"))
f <- y ~ sex + genomic(1 | id, markers = M)
invisible(hs_genomic_spectral_study(f, d[1:200, ], ctl))  # may be ineligible; JIT only
M_full <- M
invisible(hs_genomic_spectral_study(f, d, ctl))
runs <- lapply(1:5, function(i) hs_genomic_spectral_study(f, d, ctl))
secs <- do.call(rbind, lapply(runs, `[[`, "seconds"))
cat("status:", vapply(runs, `[[`, "", "status"), "\n")
cat("mismatches:", unlist(lapply(runs, `[[`, "mismatches")), "\n")
cat(sprintf("#421 reference (public route)  median %6.2f s  (%s)\n", median(secs[, "reference"]),
            paste(sprintf("%.2f", secs[, "reference"]), collapse = ", ")))
cat(sprintf("#421 spectral candidate        median %6.2f s  (%s)\n", median(secs[, "spectral"]),
            paste(sprintf("%.2f", secs[, "spectral"]), collapse = ", ")))
cat("Threads:", JuliaCall::julia_eval("Threads.nthreads()"), " BLAS:",
    JuliaCall::julia_eval("BLAS.get_num_threads()"), "\n")
