#!/usr/bin/env Rscript

# Match HSquared.jl's comparator/prepare_blupf90_multitrait.jl. Keep the
# original R filenames so existing renumf90 commands continue to work.
args <- commandArgs(trailingOnly = TRUE)
option <- function(name, default) {
  prefix <- paste0("--", name, "=")
  values <- substring(args[startsWith(args, prefix)], nchar(prefix) + 1L)
  if (length(values) == 0L) return(default)
  if (length(values) != 1L || !nzchar(values)) {
    stop("Supply one value for --", name, ".", call. = FALSE)
  }
  values
}
write_dir <- option("write", "")
start <- option("start", "target")
if (!start %in% c("target", "neutral") ||
    any(!grepl("^--(write|start)=", args))) {
  stop("Use --write=DIR and --start=target or --start=neutral.", call. = FALSE)
}

repo <- Sys.getenv("HSQUARED_REPO", unset = getwd())
fixture_dir <- file.path(repo, "tests", "testthat", "fixtures", "phase4_multitrait_parity")
if (!dir.exists(fixture_dir)) {
  stop(
    "Could not find the Phase 4 fixture. Run from the hsquared repo root or ",
    "set HSQUARED_REPO=/path/to/hsquared.",
    call. = FALSE
  )
}

# Type inference would collapse IDs such as 01 and 1 before we build the map.
read_fixture <- function(file, columns) {
  data <- utils::read.csv(
    file.path(fixture_dir, file),
    colClasses = "character",
    na.strings = c("", "NA"),
    check.names = FALSE
  )
  if (!nrow(data) || anyDuplicated(names(data)) || !all(columns %in% names(data))) {
    stop(file, " needs rows with columns ", paste(columns, collapse = ", "), ".",
         call. = FALSE)
  }
  data[columns]
}

number <- function(x, field) {
  value <- suppressWarnings(as.numeric(x))
  if (any(!is.finite(value))) {
    stop(field, " must contain finite numbers.", call. = FALSE)
  }
  value
}

traits <- c("trait1", "trait2")
covariance <- function(file) {
  dat <- read_fixture(file, c("trait", traits))
  if (nrow(dat) != 2L || !setequal(dat$trait, traits)) {
    stop(file, " needs one row per trait.", call. = FALSE)
  }
  dat <- dat[match(traits, dat$trait), traits]
  mat <- vapply(dat, number, numeric(2), field = file)
  if (mat[1, 2] != mat[2, 1] || inherits(try(chol(mat), silent = TRUE), "try-error")) {
    stop(file, " must be symmetric and positive definite.", call. = FALSE)
  }
  mat
}

ped <- read_fixture("pedigree.csv", c("animal", "sire", "dam"))
pheno <- read_fixture("phenotypes.csv", c("record", "animal", "x", traits))
if (anyNA(ped$animal) || any(ped$animal == "0") || anyDuplicated(ped$animal)) {
  stop("Missing, zero or duplicate pedigree animal ID.", call. = FALSE)
}
if (anyNA(pheno$record) || anyDuplicated(pheno$record)) {
  stop("Missing or duplicate phenotype record ID.", call. = FALSE)
}

# Zero denotes an unknown parent only. Translate by label, never by position.
code <- function(ids, field, parent = FALSE) {
  index <- match(ids, ped$animal)
  if (parent) index[ids %in% "0"] <- 0L
  if (anyNA(index)) {
    stop("Unknown ", field, " ID in fixture: ", ids[which(is.na(index))[1L]],
         call. = FALSE)
  }
  index
}
ped_out <- data.frame(
  animal = seq_len(nrow(ped)),
  sire = code(ped$sire, "sire", TRUE),
  dam = code(ped$dam, "dam", TRUE)
)
# Check ancestry without reordering the codes assigned by the Julia emitter.
pending <- ped_out$animal
while (length(pending)) {
  blocked <- with(ped_out, sire %in% pending | dam %in% pending)
  if (sum(blocked) == length(pending)) {
    stop("Pedigree contains an ancestry cycle.", call. = FALSE)
  }
  pending <- which(blocked)
}

dat_out <- data.frame(
  trait1 = number(pheno$trait1, "trait1"),
  trait2 = number(pheno$trait2, "trait2"),
  intercept = 1L,
  x = number(pheno$x, "x"),
  animal = code(pheno$animal, "phenotype animal")
)
if (any(dat_out[traits] == 0)) {
  stop("BLUPF90 treats zero phenotypes as missing. Use the complete fixture.",
       call. = FALSE)
}

G0 <- covariance("expected_genetic_covariance.csv")
R0 <- covariance("expected_residual_covariance.csv")
# Target rows are always in trait order and independent of optimizer starts.
targets <- data.frame(
  quantity = rep(c("G0", "R0"), each = 4L),
  row = rep(traits, each = 2L, times = 2L),
  column = rep(traits, 4L),
  value = c(t(G0), t(R0))
)

# The neutral matrices are the two-trait starts used in the twin's 2026-06-29
# blupf90+ comparison. Starting at zero can fix a covariance at zero.
if (start == "neutral") {
  G0 <- matrix(c(0.3, 0.05, 0.05, 0.3), 2L)
  R0 <- matrix(c(0.5, 0.02, 0.02, 0.5), 2L)
}

script <- sub("^--file=", "", grep("^--file=", commandArgs(), value = TRUE))
# Rscript encodes spaces in its own --file argument on Unix.
if (!file.exists(script)) script <- gsub("~+~", " ", script, fixed = TRUE)
template_dir <- dirname(normalizePath(script, mustWork = TRUE))
render <- function(template) {
  lines <- readLines(file.path(template_dir, template), warn = FALSE)
  lines <- sub("__DATAFILE__", "multivariate-animal.dat", lines, fixed = TRUE)
  lines <- sub("__PEDFILE__", "multivariate-animal.ped", lines, fixed = TRUE)
  lines <- sub("__NANIMALS__", nrow(ped), lines, fixed = TRUE)
  rows <- function(m) paste(sprintf("%.15g %.15g", m[, 1], m[, 2]), collapse = "\n")
  lines <- sub("__G0__", rows(G0), lines, fixed = TRUE)
  sub("__R0__", rows(R0), lines, fixed = TRUE)
}
renum <- render("multivariate-animal.renf90")
direct <- render("multivariate-animal.par")

cat("Prepared BLUPF90-family candidate fixture\n")
cat("  data rows:", nrow(dat_out), "\n")
cat("  pedigree rows:", nrow(ped_out), "\n")
cat("  covariance start:", start, "\n")
cat("  write dir:", if (nzchar(write_dir)) write_dir else "<dry-run only>", "\n")

if (!nzchar(write_dir)) {
  cat("Dry run only. Re-run with --write=/path/to/output to create flat files.\n")
  quit(status = 0)
}

output <- function(name) file.path(write_dir, name)
prior_run <- c("renf90.par", "renf90.dat", "renadd03.ped", "blupf90.log", "solutions")
if (any(file.exists(output(prior_run)))) {
  stop("Found earlier BLUPF90 output. Use --write with a fresh directory.",
       call. = FALSE)
}
dir.create(write_dir, recursive = TRUE, showWarnings = FALSE)
flat_file <- function(data, name) {
  utils::write.table(data, output(name), row.names = FALSE, col.names = FALSE,
                     quote = FALSE)
}
flat_file(dat_out, "multivariate-animal.dat")
flat_file(ped_out, "multivariate-animal.ped")
utils::write.csv(
  data.frame(animal = ped$animal, code = ped_out$animal),
  output("animal_id_map.csv"),
  row.names = FALSE
)
utils::write.csv(targets, output("hsquared_targets.csv"), row.names = FALSE,
                 quote = FALSE)
writeLines(renum, output("multivariate-animal.renf90"))
writeLines(direct, output("multivariate-animal.par"))
writeLines(
  c(
    "Phase 4 bivariate animal model from hsquared.",
    paste("Starting covariances =", start),
    "Data columns are trait1, trait2, intercept, x and animal code.",
    "Run renumf90 multivariate-animal.renf90, then blupf90+ renf90.par.",
    "Map renumbered solutions through renadd03.ped and animal_id_map.csv.",
    "hsquared_targets.csv contains the Julia estimates for comparison.",
    "Record versions, convergence and estimates before drawing conclusions."
  ),
  output("README.txt")
)
cat("Wrote BLUPF90-family comparator files to:", write_dir, "\n")
