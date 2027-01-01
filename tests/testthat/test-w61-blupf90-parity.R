# The Phase 4 fixture is shared with HSquared.jl. Compare every record,
# including the empty records consumed by renumf90, not just file sizes.
w61_fixture <- function() {
  testthat::test_path("fixtures", "phase4_multitrait_parity")
}

w61_script <- function() {
  path <- file.path("comparator-scripts", "blupf90", "prepare-multivariate-animal.R")
  script <- testthat::test_path("..", "..", "inst", path)
  if (!file.exists(script)) {
    script <- system.file(path, package = "hsquared", mustWork = TRUE)
  }
  script
}

w61_packet <- function(dir, ..., repo = testthat::test_path("..", ".."),
                       script = w61_script()) {
  args <- c("--vanilla", script, paste0("--write=", dir), ...)
  log <- suppressWarnings(system2(
    file.path(R.home("bin"), "Rscript"),
    shQuote(args),
    stdout = TRUE,
    stderr = TRUE,
    env = paste0("HSQUARED_REPO=", shQuote(normalizePath(repo)))
  ))
  if (!is.null(attr(log, "status"))) {
    stop(paste(log, collapse = "\n"), call. = FALSE)
  }
  invisible(log)
}

w61_matrix <- function(name) {
  file <- file.path(w61_fixture(), paste0("expected_", name, ".csv"))
  as.matrix(utils::read.csv(file, row.names = 1L))
}

test_that("RENUMF90 reads the same model and full precision starts as HSquared.jl", {
  dir <- withr::local_tempdir(pattern = "two traits ")
  scripts <- withr::local_tempdir(pattern = "script path ")
  script <- w61_script()
  for (file in c(basename(script), "multivariate-animal.par", "multivariate-animal.renf90")) {
    stopifnot(file.copy(file.path(dirname(script), file), scripts))
  }
  w61_packet(dir, script = file.path(scripts, basename(script)))
  # HSquared.jl comparator/prepare_blupf90_multitrait.jl, with R filenames.
  renum <- readLines(file.path(dir, "multivariate-animal.renf90"))
  expect_identical(renum, c(
    "DATAFILE", "multivariate-animal.dat", "TRAITS", "1 2",
    "FIELDS_PASSED TO OUTPUT", "", "WEIGHT(S)", "",
    "RESIDUAL_VARIANCE",
    "0.263112353813569 0.000307890389649347",
    "0.000307890389649347 0.0906582303261327",
    "EFFECT", "3 3 cross alpha", "EFFECT", "4 4 cov",
    "EFFECT", "5 5 cross alpha", "RANDOM", "animal",
    "FILE", "multivariate-animal.ped", "FILE_POS", "1 2 3 0 0",
    "(CO)VARIANCES",
    "0.603628485824786 0.111950277319089",
    "0.111950277319089 0.270353350669321", "OPTION method VCE"
  ))
  direct <- readLines(file.path(dir, "multivariate-animal.par"))
  expect_identical(direct[match("WEIGHT(S)", direct) + 3:5],
                   c("3 3 1 cross", "4 4 1 cov", "5 5 20 cross"))
  expect_identical(direct[match("RANDOM_RESIDUAL VALUES", direct) + 1:2],
                   renum[10:11])
  expect_identical(direct[match("(CO)VARIANCES", direct) + 1:2], renum[25:26])

  targets <- utils::read.csv(file.path(dir, "hsquared_targets.csv"))
  expect_identical(names(targets), c("quantity", "row", "column", "value"))
  expect_identical(targets$quantity, rep(c("G0", "R0"), each = 4))
  expect_identical(targets$row, rep(c("trait1", "trait2"), each = 2, times = 2))
  expect_identical(targets$column, rep(c("trait1", "trait2"), 4))
  expect_equal(targets$value, c(t(w61_matrix("genetic_covariance")),
                                t(w61_matrix("residual_covariance"))), tolerance = 0)
})

test_that("a neutral start changes neither the reference nor the estimand", {
  dir <- withr::local_tempdir()
  w61_packet(dir, "--start=neutral")
  for (ext in c("par", "renf90")) {
    lines <- readLines(file.path(dir, paste0("multivariate-animal.", ext)))
    r <- which(lines %in% c("RESIDUAL_VARIANCE", "RANDOM_RESIDUAL VALUES"))
    expect_identical(lines[r + 1:2], c("0.5 0.02", "0.02 0.5"))
    expect_identical(lines[match("(CO)VARIANCES", lines) + 1:2],
                     c("0.3 0.05", "0.05 0.3"))
  }
  targets <- utils::read.csv(file.path(dir, "hsquared_targets.csv"))
  expect_equal(targets$value[c(2, 6)], c(0.111950277319089, 0.000307890389649347),
               tolerance = 0)
  expect_error(w61_packet(dir, "--start=diagonal"), "start")
})

w61_copy <- function(repo) {
  path <- file.path(repo, "tests", "testthat", "fixtures", basename(w61_fixture()))
  dir.create(path, recursive = TRUE)
  files <- list.files(w61_fixture(), pattern = "[.]csv$", full.names = TRUE)
  stopifnot(all(file.copy(files, path)))
  path
}

test_that("IDs survive independent row permutations and numeric-looking labels", {
  repo <- withr::local_tempdir()
  fx <- w61_copy(repo)
  dir <- file.path(repo, "out")
  ped <- utils::read.csv(file.path(fx, "pedigree.csv"))
  pheno <- utils::read.csv(file.path(fx, "phenotypes.csv"))
  ids <- c("01", "1", as.character(101:118))
  rename <- function(id) c("0", ids)[match(id, c("0", ped$animal))]
  pheno$animal <- rename(pheno$animal)
  ped[] <- lapply(ped, rename)
  ped <- ped[nrow(ped):1, ]
  pheno <- pheno[order(pheno$x, pheno$record), ]
  utils::write.csv(ped, file.path(fx, "pedigree.csv"), row.names = FALSE)
  utils::write.csv(pheno, file.path(fx, "phenotypes.csv"), row.names = FALSE)
  w61_packet(dir, repo = repo)
  map <- utils::read.csv(file.path(dir, "animal_id_map.csv"),
                         colClasses = c("character", "integer"))
  expect_identical(names(map), c("animal", "code"))
  expect_identical(map$animal, ped$animal)
  expect_identical(map$code, seq_len(nrow(ped)))
  data <- utils::read.table(file.path(dir, "multivariate-animal.dat"))
  expect_identical(map$animal[data[[5]]], pheno$animal)
  expect_equal(data[[1]], pheno$trait1, tolerance = 0)
  expect_equal(data[[2]], pheno$trait2, tolerance = 0)
  expect_true(all(data[[3]] == 1L))
  expect_equal(data[[4]], pheno$x, tolerance = 0)
  pedigree <- utils::read.table(file.path(dir, "multivariate-animal.ped"))
  for (j in 1:3) {
    expect_identical(c("0", map$animal)[pedigree[[j]] + 1L], ped[[j]])
  }
})

test_that("bad fixture inputs fail before any comparator files are written", {
  repo <- withr::local_tempdir()
  fx <- w61_copy(repo)
  dir <- file.path(repo, "out")
  reject <- function(file, i, j, value, pattern) {
    path <- file.path(fx, paste0(file, ".csv"))
    x <- utils::read.csv(path, colClasses = "character")
    x[i, j] <- value
    utils::write.csv(x, path, row.names = FALSE)
    expect_error(w61_packet(dir, repo = repo), pattern)
    expect_false(dir.exists(dir))
    file.copy(file.path(w61_fixture(), basename(path)), path, overwrite = TRUE)
  }
  reject("pedigree", 2, "animal", "f1", "duplicate")
  reject("pedigree", 1, "animal", "0", "animal")
  reject("pedigree", 8, "sire", "ghost", "sire")
  reject("pedigree", 2, "dam", NA, "dam")
  reject("pedigree", 1, "sire", "a1", "cycle")
  reject("phenotypes", 1, "animal", "ghost", "animal")
  reject("phenotypes", 1, "trait1", "Inf", "trait1")
  reject("phenotypes", 1, "trait2", 0, "missing")
  reject("phenotypes", 1, "x", "oops", "x")
  reject("expected_residual_covariance", 1, "trait2", 0, "symmetric")
  reject("expected_genetic_covariance", 1, "trait1", -1, "positive definite")
  reject("expected_genetic_covariance", 1, "trait", "trait2", "trait")
})

test_that("preparing another start cannot reuse a previous run's estimates", {
  dir <- withr::local_tempdir()
  w61_packet(dir)
  par <- file.path(dir, "multivariate-animal.renf90")
  original <- readLines(par)
  writeLines("old run", file.path(dir, "blupf90.log"))
  expect_error(w61_packet(dir, "--start=neutral"), "fresh directory")
  expect_identical(readLines(par), original)
  expect_identical(readLines(file.path(dir, "blupf90.log")), "old run")
})

test_that("exported data and covariances reproduce the Julia REML point", {
  dir <- withr::local_tempdir()
  w61_packet(dir, "--start=neutral")
  read <- function(ext) {
    as.matrix(utils::read.table(file.path(dir, paste0("multivariate-animal.", ext))))
  }
  dat <- read("dat")
  ped <- read("ped")
  map <- utils::read.csv(file.path(dir, "animal_id_map.csv"))
  target <- utils::read.csv(file.path(dir, "hsquared_targets.csv"))
  G <- matrix(target$value[target$quantity == "G0"], 2, byrow = TRUE)
  R <- matrix(target$value[target$quantity == "R0"], 2, byrow = TRUE)

  # Tabular numerator relationship matrix. The canonical fixture is in
  # parent-first order and includes six inbred animals.
  A <- diag(nrow(ped))
  for (i in seq_len(nrow(ped))) {
    parents <- ped[i, 2:3]
    stopifnot(ped[i, 1] == i, all(parents < i))
    j <- seq_len(i - 1L)
    A[i, j] <- A[j, i] <- colSums(A[parents, j, drop = FALSE]) / 2
    if (all(parents > 0)) A[i, i] <- 1 + A[parents[1], parents[2]] / 2
  }
  expect_equal(sum(diag(A) == 1.125), 6L)

  # Stack by trait. Evaluate the full restricted likelihood at Julia's
  # covariance estimates, independently of the BLUPF90 starting values.
  y <- c(dat[, 1:2])
  X <- kronecker(diag(2), dat[, 3:4])
  id <- dat[, 5]
  V <- kronecker(G, A[id, id]) + kronecker(R, diag(nrow(dat)))
  L <- t(chol(V))
  Xw <- forwardsolve(L, X)
  yw <- forwardsolve(L, y)
  beta <- qr.solve(Xw, yw)
  error <- yw - Xw %*% beta
  loglik <- -sum(log(diag(L))) - sum(log(diag(chol(crossprod(Xw))))) -
    (sum(error^2) + (length(y) - ncol(X)) * log(2 * pi)) / 2
  ebv <- kronecker(G, A[, id]) %*% backsolve(t(L), error)
  expected <- w61_matrix("ebv")
  codes <- map$code[match(rownames(expected), map$animal)]
  meta <- utils::read.csv(file.path(w61_fixture(), "expected_metadata.csv"))
  expect_lt(abs(loglik - as.numeric(meta$value[meta$key == "loglik"])), 1e-8)
  expect_lt(max(abs(beta - c(w61_matrix("beta")))), 1e-8)
  expect_lt(max(abs(matrix(ebv, ncol = 2)[codes, ] - expected)), 1e-8)
  expect_lt(max(abs(diag(G) / diag(G + R) - w61_matrix("heritability"))), 1e-8)
})
