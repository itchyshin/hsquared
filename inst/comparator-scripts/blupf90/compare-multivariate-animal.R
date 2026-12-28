# Read a single Phase 4 BLUPF90+ run. See inst/comparator-scripts/README.md.
# The reference is the Julia fixture, never the starting values in the .par.
compare_multivariate_animal <- function(
  path,
  fixture = file.path("tests", "testthat", "fixtures", "phase4_multitrait_parity"),
  renumbered = TRUE
) {
  if (!isTRUE(renumbered) && !identical(renumbered, FALSE)) {
    stop("Specify renumbered = TRUE for renumf90 or FALSE for direct input.")
  }
  log <- trimws(readLines(file.path(path, "blupf90.log")))
  one <- function(pattern, label) {
    index <- grep(pattern, log)
    if (length(index) != 1L) {
      stop("Expected exactly one ", label, " in blupf90.log.", call. = FALSE)
    }
    index
  }
  version <- log[one("^BLUPF90[+] +ver[.] ", "BLUPF90+ version")]
  line <- log[one("^In round +[0-9]+ +convergence *= *", "convergence record")]
  rounds <- as.integer(strsplit(line, " +")[[1]][3L])
  convergence <- suppressWarnings(as.numeric(sub("^.*= *", "", line)))
  if (is.na(rounds) || rounds < 1L || !is.finite(convergence) ||
      convergence < 0 || convergence > 1e-10) {
    stop("Check the final BLUPF90+ convergence criterion (required <= 1e-10).")
  }

  check_covariance <- function(m, label) {
    if (any(!is.finite(m)) || !isSymmetric(unname(m)) ||
        inherits(try(chol(m), silent = TRUE), "try-error")) {
      stop(label, " covariance must be finite, symmetric and positive definite.")
    }
    m
  }
  covariance <- function(pattern, label) {
    index <- one(pattern, label)
    rows <- strsplit(log[index + 1:2], "[[:space:]]+")
    values <- suppressWarnings(as.numeric(unlist(rows)))
    if (any(lengths(rows) != 2L)) {
      stop(label, " covariance needs two rows of two finite numbers.")
    }
    check_covariance(matrix(values, nrow = 2L, byrow = TRUE), label)
  }
  G <- covariance("^Genetic variance[(]s[)] for effect +3$", "Genetic")
  R <- covariance("^Residual variance[(]s[)]$", "Residual")

  # BLUPF90+ emits one row per (trait, effect, level). Use both maps:
  # fixture animal -> input code -> renumbered level in solutions.
  reference <- function(name) {
    file <- file.path(fixture, paste0("expected_", name, ".csv"))
    utils::read.csv(file, row.names = 1L, colClasses = "character")
  }
  ebv <- reference("ebv")
  ids <- rownames(ebv)
  codes <- seq_along(ids)
  map <- utils::read.csv(
    file.path(path, "animal_id_map.csv"),
    colClasses = c("character", "integer")
  )
  if (!identical(names(map), c("animal", "code")) ||
      !setequal(map$animal, ids) || !identical(sort(map$code, na.last = TRUE), codes)) {
    stop("animal_id_map.csv must match each fixture animal to exactly one code.")
  }
  animal_levels <- map$code[match(ids, map$animal)]
  if (renumbered) {
    ped <- utils::read.table(file.path(path, "renadd03.ped"))
    if (ncol(ped) != 10L || !identical(sort(ped[[1]], na.last = TRUE), codes) ||
        !identical(sort(ped[[10]], na.last = TRUE), codes)) {
      stop("renadd03.ped must give one level per input code in columns 1 and 10.")
    }
    animal_levels <- ped[[1]][match(animal_levels, ped[[10]])]
  }

  sol <- utils::read.table(file.path(path, "solutions"), skip = 1L)
  if (ncol(sol) != 4L || !all(vapply(sol, is.numeric, logical(1))) ||
      any(!is.finite(as.matrix(sol)))) {
    stop("Expected four finite numeric columns in solutions.")
  }
  keys <- paste(sol[[1]], sol[[2]], sol[[3]])
  expected <- paste(
    rep(1:2, each = length(ids) + 2L),
    c(1L, 2L, rep(3L, length(ids))),
    c(1L, 1L, animal_levels)
  )
  if (anyDuplicated(keys) || !setequal(keys, expected)) {
    stop("Expected one row in solutions for each trait, effect and level.")
  }
  values <- matrix(sol[[4]][match(expected, keys)], ncol = 2L)
  beta <- values[1:2, ]
  breeding <- values[-(1:2), ]

  traits <- c("trait1", "trait2")
  target <- function(data, rows = traits, columns = traits) {
    if (!setequal(rownames(data), rows) || !setequal(names(data), columns)) {
      stop("Unexpected row or column labels in the Julia fixture.")
    }
    m <- as.matrix(data[rows, columns, drop = FALSE])
    storage.mode(m) <- "double"
    m
  }
  G0 <- check_covariance(target(reference("genetic_covariance")), "Julia genetic")
  R0 <- check_covariance(target(reference("residual_covariance")), "Julia residual")
  bv <- target(ebv, ids)
  # 1e-3 would accept a diagonal residual even though Julia estimates 0.000308.
  compare <- function(quantity, target, estimate, tolerance = 1e-4) {
    target <- as.numeric(target)
    estimate <- as.numeric(estimate)
    if (length(quantity) != length(target) || length(target) != length(estimate) ||
        any(!is.finite(c(target, estimate)))) {
      stop("Expected one finite target and estimate per quantity.")
    }
    difference <- abs(estimate - target)
    data.frame(
      quantity, target, estimate, difference, tolerance,
      verdict = ifelse(difference <= tolerance, "pass", "fail")
    )
  }
  entries <- c("[1,1]", "[1,2]", "[2,2]")
  upper <- upper.tri(G, diag = TRUE)
  summary <- rbind(
    compare(paste0("G", entries), G0[upper], G[upper]),
    compare(paste0("R", entries), R0[upper], R[upper]),
    compare(
      paste("h2 trait", 1:2),
      target(reference("heritability"), columns = "h2"),
      diag(G) / diag(G + R)
    ),
    compare(
      paste(c("Intercept", "x"), "trait", rep(1:2, each = 2)),
      target(reference("beta"), c("Intercept", "x")),
      beta
    ),
    compare(paste("EBV", ids, "trait", rep(1:2, each = length(ids))), bv, breeding),
    compare(
      paste("EBV correlation trait", 1:2),
      c(1, 1),
      diag(stats::cor(bv, breeding)),
      tolerance = 0.001
    )
  )
  list(version = version, rounds = rounds, convergence = convergence, summary = summary)
}
