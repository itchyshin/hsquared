#!/usr/bin/env Rscript
# Allowed-skips check for the live R suite. Replaces a "zero skipped tests" rule
# with a list (tools/allowed-skips.tsv) and fails on anything else.
#
# Run from the package root:
#   HSQUARED_JULIA_PROJECT=/path/to/HSquared.jl Rscript tools/check_skips.R
#   Rscript tools/check_skips.R results.rds      # check a saved results object
#   Rscript tools/check_skips.R --self-test      # only the self-checks
#
# The list is for a current Julia, not 1.10: the genome-wide fixture entry skips
# only when Julia is not 1.10, so on 1.10 it is stale and fails.
#
# Fails when: a skip is unlisted; a listed skip has another reason, or skips more
# than once; any failure or error; a tests/testthat/test-*.R file has no results;
# total expectations (all kinds, including tests that do not use Julia) fall
# below SKIPS_FLOOR; or a listed skip no longer skips (stale: remove it).
SKIPS_FLOOR <- 6400L  # last run: 6749 expectations in 152 files

# One row per expectation: file, test, kind, message.
skips_flatten <- function(results) {
  rows <- lapply(results, function(tst) {
    lapply(tst$results, function(res) {
      kind <- c(expectation_skip = "skip", expectation_failure = "failure",
                expectation_error = "error", expectation_success = "success")
      k <- kind[intersect(names(kind), class(res))]
      data.frame(file = tst$file, test = tst$test,
                 kind = if (length(k)) k[[1L]] else "other",
                 message = paste(conditionMessage(res), collapse = " "),
                 stringsAsFactors = FALSE)
    })
  })
  rows <- unlist(rows, recursive = FALSE)
  if (!length(rows)) {
    return(data.frame(file = character(), test = character(), kind = character(),
                      message = character(), stringsAsFactors = FALSE))
  }
  do.call(rbind, rows)
}

# Pure comparison. rows: file, test, kind, message. allowed: file, test,
# reason_pattern, why. test_files: names of the test-*.R files on disk.
# Returns list(ok, problems, total).
skips_compare <- function(rows, allowed, test_files = unique(rows$file),
                          floor = SKIPS_FLOOR) {
  p <- character()
  bad <- rows[rows$kind %in% c("failure", "error"), , drop = FALSE]
  for (i in seq_len(nrow(bad))) {
    p <- c(p, sprintf("%s of '%s' in %s: %s", toupper(bad$kind[i]), bad$test[i],
                      bad$file[i], substr(bad$message[i], 1, 200)))
  }
  for (f in setdiff(test_files, rows$file)) p <- c(p, sprintf("NO RESULTS for %s", f))
  total <- nrow(rows)
  if (total < floor) {
    p <- c(p, sprintf("Only %d expectations ran; the floor is %d.", total, floor))
  }
  skipped <- rows[rows$kind == "skip", , drop = FALSE]
  key <- paste(skipped$file, skipped$test, sep = "\r")
  akey <- paste(allowed$file, allowed$test, sep = "\r")
  for (i in seq_len(nrow(skipped))) {
    h <- match(key[i], akey)
    if (is.na(h)) {
      p <- c(p, sprintf("UNLISTED SKIP in %s, test '%s': %s", skipped$file[i],
                        skipped$test[i], substr(skipped$message[i], 1, 200)))
    } else if (!grepl(allowed$reason_pattern[h], skipped$message[i])) {
      p <- c(p, sprintf("WRONG SKIP REASON in %s, test '%s': got '%s'",
                        skipped$file[i], skipped$test[i], substr(skipped$message[i], 1, 200)))
    }
  }
  for (k in unique(key[duplicated(key)])) {
    p <- c(p, sprintf("REPEATED SKIP (a listed test skips more than once): %s",
                      sub("\r", " / ", k)))
  }
  for (h in which(!akey %in% key)) {
    p <- c(p, sprintf("STALE ENTRY: '%s' in %s no longer skips; remove it from tools/allowed-skips.tsv.",
                      allowed$test[h], allowed$file[h]))
  }
  list(ok = !length(p), problems = p, total = total,
       counts = c(failed = sum(rows$kind == "failure"), errors = sum(rows$kind == "error"),
                  skipped = nrow(skipped)))
}

# Read and validate the list; stops on a loose or duplicated entry.
skips_read_allowed <- function(path) {
  a <- utils::read.delim(path, quote = "", comment.char = "", stringsAsFactors = FALSE,
                         colClasses = "character")
  p <- a$reason_pattern
  bad <- !nzchar(p) | !startsWith(p, "^") | nchar(p) < 20L |
    vapply(p, function(x) isTRUE(grepl(x, "")), logical(1))
  if (any(bad)) {
    stop("Loose reason_pattern (needs a leading ^, 20+ characters, must not match \"\"): ",
         paste(a$test[bad], collapse = "; "), call. = FALSE)
  }
  if (anyDuplicated(a[c("file", "test")])) {
    stop("Duplicate (file, test) row in ", path, call. = FALSE)
  }
  a
}

skips_self_test <- function() {
  mk <- function(file, test, kind, message = "") {
    data.frame(file = file, test = test, kind = kind, message = message,
               stringsAsFactors = FALSE)
  }
  pat <- "^Reason: legacy envelope only"
  allowed <- data.frame(file = "a.R", test = "t1", reason_pattern = pat, why = "x",
                        stringsAsFactors = FALSE)
  skip1 <- mk("a.R", "t1", "skip", "Reason: legacy envelope only")
  base <- rbind(mk("b.R", "ok", "success"), skip1)
  run <- function(rows, files = c("a.R", "b.R")) skips_compare(rows, allowed, files, floor = 2L)
  expect_fail <- function(nm, res, pat) {
    if (res$ok || !any(grepl(pat, res$problems))) stop("check_skips self-test failed: ", nm, call. = FALSE)
  }
  if (!run(base)$ok) stop("check_skips self-test failed: clean", call. = FALSE)
  expect_fail("unlisted", run(rbind(base, mk("c.R", "n", "skip", "r"))), "UNLISTED SKIP")
  expect_fail("wrong reason", run(rbind(mk("b.R", "ok", "success"), mk("a.R", "t1", "skip", "Reason: other"))),
              "WRONG SKIP REASON")
  expect_fail("stale", run(mk("b.R", "ok", "success")), "STALE ENTRY")
  expect_fail("failure", run(rbind(base, mk("b.R", "x", "failure", "boom"))), "FAILURE")
  expect_fail("error", run(rbind(base, mk("b.R", "x", "error", "boom"))), "ERROR")
  expect_fail("missing file", run(base, c("a.R", "b.R", "gone.R")), "NO RESULTS for gone.R")
  expect_fail("below floor", skips_compare(base, allowed, c("a.R", "b.R"), floor = 99L), "floor is 99")
  expect_fail("zero expectations", skips_compare(base[0, ], allowed, character(), floor = 1L), "floor is 1")
  expect_fail("repeated skip", run(rbind(base, skip1)), "REPEATED SKIP")
  tsv <- tempfile(fileext = ".tsv")
  write_tsv <- function(pattern, n = 1L) {
    writeLines(c("file\ttest\treason_pattern\twhy",
                 rep(paste("a.R", "t1", pattern, "x", sep = "\t"), n)), tsv)
  }
  loose <- c("", "^", "Reason: legacy envelope only", "^Reason: short", "^.*", "^Reason: legacy|")
  for (l in loose) {
    write_tsv(l)
    if (!inherits(try(skips_read_allowed(tsv), silent = TRUE), "try-error")) {
      stop("check_skips self-test failed: loose pattern accepted: '", l, "'", call. = FALSE)
    }
  }
  write_tsv(pat, 2L)
  if (!inherits(try(skips_read_allowed(tsv), silent = TRUE), "try-error")) {
    stop("check_skips self-test failed: duplicate row accepted", call. = FALSE)
  }
  write_tsv(pat)
  skips_read_allowed(tsv)
  invisible(TRUE)
}

skips_main <- function(args) {
  skips_self_test()
  cat("check_skips self-tests passed.\n")
  if (identical(args, "--self-test")) return(invisible(0L))
  allowed <- skips_read_allowed("tools/allowed-skips.tsv")
  files <- list.files("tests/testthat", pattern = "^test-.*[.]R$")
  if (length(args) >= 1L) {
    results <- readRDS(args[[1L]])
  } else {
    proj <- Sys.getenv("HSQUARED_JULIA_PROJECT")
    if (!nzchar(proj) || !dir.exists(proj)) {
      stop("HSQUARED_JULIA_PROJECT must name an existing directory for a live run (got '",
           proj, "').", call. = FALSE)
    }
    Sys.setenv(HSQUARED_JULIA_TESTS = "true", NOT_CRAN = "true", HSQUARED_REQUIRE_BRIDGE = "true")
    results <- testthat::test_local(".", reporter = "silent", stop_on_failure = FALSE,
                                    stop_on_warning = FALSE)
    save_to <- Sys.getenv("HSQUARED_SKIPS_SAVE")
    if (nzchar(save_to)) saveRDS(results, save_to)
  }
  out <- skips_compare(skips_flatten(results), allowed, files)
  cn <- out$counts
  cat(sprintf("Expectations (all tests): %d | failed: %d | errors: %d | skipped: %d | allowed entries: %d | test files: %d\n",
              out$total, cn[["failed"]], cn[["errors"]], cn[["skipped"]], nrow(allowed), length(files)))
  if (out$ok) {
    cat("OK: every skip is on the allowed list with the listed reason.\n")
    return(invisible(0L))
  }
  cat("FAIL:\n", paste0("  - ", out$problems, "\n"), sep = "")
  invisible(1L)
}

# tools/v07_genomic_boundary_oracle.R (hash-pinned) reads the --file= argument
# and fails on a relative path, so a plain `Rscript tools/check_skips.R` runs
# the check in a child `Rscript -e` process, which has no --file=.
if (sys.nframe() == 0L) {
  cmd <- commandArgs(trailingOnly = FALSE)
  args <- commandArgs(trailingOnly = TRUE)
  if (any(startsWith(cmd, "--file="))) {
    child <- c("-e", shQuote(sprintf('source("tools/check_skips.R"); quit(status = skips_main(%s))',
                                     paste(deparse(args), collapse = ""))))
    status <- system2(file.path(R.home("bin"), "Rscript"), child)
  } else {
    status <- skips_main(args)
  }
  quit(save = "no", status = status)
}
