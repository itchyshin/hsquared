# From the repository root, run Rscript inst/comparator-scripts/marker-scan.R
# Add --plink2 to refit and --live to replay the 300 Julia permutations.
# With both flags PLINK fits all 301 phenotypes, including the observed one.
args <- commandArgs(trailingOnly = TRUE)
if (!all(args %in% c("--live", "--plink2"))) {
  stop("Usage: Rscript inst/comparator-scripts/marker-scan.R [--live] [--plink2]")
}
root <- Sys.getenv("HSQUARED_REPO", ".")
source(file.path(root, "inst", "tools", "marker_scan_comparator.R"))
fixtures <- file.path(root, "tests", "testthat", "fixtures")
panel <- read_scan_panel(file.path(fixtures, "genome_wide_scan_parity"))
orders <- NULL
if ("--live" %in% args) {
  scan <- scan_bridge(panel)
  orders <- scan_orders(nrow(panel$M))
}
ref <- scan_reference(panel, orders)
if ("--live" %in% args) {
  check_scan_bridge(scan, ref)
  message(sprintf("Live gwas() matched. Add-one p and LOD cutoff use %d permutations.",
                  ncol(orders)))
}
stored <- read_plink_scan(file.path(fixtures, "plink2_marker_scan", "scan.y.glm.linear"))
plink <- check_plink_scan(stored, panel, ref)
if ("--plink2" %in% args) {
  plink <- run_plink_scan(panel, ref)
} else {
  message("Using the stored PLINK 2 report.")
}
result <- ref$table
result$plink_effect <- plink$BETA
result$plink_se <- plink$SE
result$plink_t_p <- plink$P
if (!identical(order(result$p_value), order(plink$P))) {
  stop("The PLINK and Wald tests rank the panel differently.")
}
if (!is.null(orders)) {
  result$genome_wide_p <- ref$calibration$p
  message(sprintf("Reference LOD cutoff %.8f.", ref$calibration$threshold))
}
print(result)
message("Marker order by increasing p: ", paste(plink$ID[order(plink$P)], collapse = ", "))
message("Only the single-marker regression on this fixed panel was checked.")
