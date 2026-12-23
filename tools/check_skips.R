#!/usr/bin/env Rscript
# Allowed-skips check for the live R suite.
#
# Replaces a "zero skipped tests" rule with a list of allowed skips
# (tools/allowed-skips.tsv). The check fails when:
#   * a skip is not on the list;
#   * a listed test skips for a different reason than its reason_pattern;
#   * any failure or error occurs;
#   * zero live (non-skipped) expectations ran;
#   * a listed skip no longer skips (stale entry: remove it from the list).
#
# Usage (from the package root):
#   HSQUARED_JULIA_PROJECT=/path/to/HSquared.jl \
#     Rscript -e 'source("tools/check_skips.R"); quit(status = skips_main(character()))'
#   ... skips_main("results.rds")   # check a saved results object
#   ... skips_main("--self-test")   # only run the self-checks
# (Use source(), not `Rscript tools/check_skips.R`: a test in the suite reads
# the running script path from the command line and fails on a relative one.
# `Rscript /absolute/path/tools/check_skips.R` also works.)
#
# Live mode sets HSQUARED_JULIA_TESTS, NOT_CRAN and HSQUARED_REQUIRE_BRIDGE to
# "true" and runs testthat::test_local(). HSQUARED_JULIA_PROJECT must come from
# the environment. Set HSQUARED_SKIPS_SAVE=/path/results.rds to
# keep the live results for a later re-check.

# Flatten a testthat_results object into one row per expectation.
skips_flatten <- function(results) {
  rows <- list()
  for (tst in results) {
    for (res in tst$results) {
      kind <- if (inherits(res, "expectation_skip")) {
        "skip"
      } else if (inherits(res, "expectation_failure")) {
        "failure"
      } else if (inherits(res, "expectation_error")) {
        "error"
      } else if (inherits(res, "expectation_success")) {
        "success"
      } else {
        "other"
      }
      msg <- tryCatch(conditionMessage(res), error = function(e) "")
      rows[[length(rows) + 1L]] <- data.frame(
        file = tst$file, test = tst$test, kind = kind,
        message = paste(msg, collapse = " "), stringsAsFactors = FALSE
      )
    }
  }
  if (!length(rows)) {
    return(data.frame(file = character(), test = character(),
                      kind = character(), message = character(),
                      stringsAsFactors = FALSE))
  }
  do.call(rbind, rows)
}

# Pure comparison. `rows` has columns file, test, kind, message
# (kind: success, skip, failure, error, other). `allowed` has columns file,
# test, reason_pattern (a regular expression), why.
# Returns list(ok, problems, notes, counts).
skips_compare <- function(rows, allowed) {
  problems <- character()
  notes <- character()
  skipped <- rows[rows$kind == "skip", , drop = FALSE]
  bad <- rows[rows$kind %in% c("failure", "error"), , drop = FALSE]
  n_live <- sum(rows$kind %in% c("success", "failure", "error"))

  for (i in seq_len(nrow(bad))) {
    problems <- c(problems, sprintf(
      "%s of '%s' in %s: %s", toupper(bad$kind[i]), bad$test[i],
      bad$file[i], substr(bad$message[i], 1, 200)))
  }
  if (n_live == 0L) {
    problems <- c(problems, "No live expectations ran (zero successes, failures or errors).")
  }

  seen <- rep(FALSE, nrow(allowed))
  for (i in seq_len(nrow(skipped))) {
    hit <- which(allowed$file == skipped$file[i] & allowed$test == skipped$test[i])
    if (!length(hit)) {
      problems <- c(problems, sprintf(
        "UNLISTED SKIP in %s, test '%s': %s", skipped$file[i], skipped$test[i],
        substr(skipped$message[i], 1, 200)))
      next
    }
    seen[hit] <- TRUE
    ok <- vapply(hit, function(h) {
      grepl(allowed$reason_pattern[h], skipped$message[i])
    }, logical(1))
    if (!any(ok)) {
      problems <- c(problems, sprintf(
        "WRONG SKIP REASON in %s, test '%s': got '%s'", skipped$file[i],
        skipped$test[i], substr(skipped$message[i], 1, 200)))
    }
  }
  for (h in which(!seen)) {
    msg <- sprintf(
      "STALE ENTRY: '%s' in %s no longer skips; remove it from tools/allowed-skips.tsv.",
      allowed$test[h], allowed$file[h])
    notes <- c(notes, msg)
    problems <- c(problems, msg)
  }
  list(
    ok = length(problems) == 0L, problems = problems, notes = notes,
    counts = c(live = n_live, skipped = nrow(skipped), failed = sum(rows$kind == "failure"),
               errors = sum(rows$kind == "error"))
  )
}

skips_read_allowed <- function(path) {
  utils::read.delim(path, quote = "", comment.char = "", stringsAsFactors = FALSE,
                    colClasses = "character")
}

skips_self_test <- function() {
  mk <- function(...) {
    x <- list(...)
    data.frame(file = x$file, test = x$test, kind = x$kind,
               message = x$message, stringsAsFactors = FALSE)
  }
  allowed <- data.frame(file = "a.R", test = "t1", reason_pattern = "^legacy",
                        why = "x", stringsAsFactors = FALSE)
  live <- mk(file = "b.R", test = "ok", kind = "success", message = "")
  clean <- rbind(live, mk(file = "a.R", test = "t1", kind = "skip", message = "legacy only"))
  cases <- list(
    clean = list(rows = clean, ok = TRUE, pat = NA),
    unlisted = list(rows = rbind(clean, mk(file = "c.R", test = "new", kind = "skip", message = "why")),
                    ok = FALSE, pat = "UNLISTED SKIP"),
    wrong_reason = list(rows = rbind(live, mk(file = "a.R", test = "t1", kind = "skip", message = "other")),
                        ok = FALSE, pat = "WRONG SKIP REASON"),
    stale = list(rows = live, ok = FALSE, pat = "STALE ENTRY"),
    failure = list(rows = rbind(clean, mk(file = "b.R", test = "bad", kind = "failure", message = "boom")),
                   ok = FALSE, pat = "FAILURE"),
    error = list(rows = rbind(clean, mk(file = "b.R", test = "bad", kind = "error", message = "boom")),
                 ok = FALSE, pat = "ERROR"),
    zero_live = list(rows = mk(file = "a.R", test = "t1", kind = "skip", message = "legacy"),
                     ok = FALSE, pat = "No live expectations")
  )
  for (nm in names(cases)) {
    cs <- cases[[nm]]
    res <- skips_compare(cs$rows, allowed)
    pass <- identical(res$ok, cs$ok) &&
      (is.na(cs$pat) || any(grepl(cs$pat, res$problems)))
    if (!pass) stop("check_skips self-test failed: ", nm, call. = FALSE)
  }
  invisible(TRUE)
}

skips_main <- function(args) {
  skips_self_test()
  cat("check_skips self-tests passed (clean, unlisted, wrong reason, stale, failure, error, zero live).\n")
  if (identical(args, "--self-test")) return(invisible(0L))

  allowed <- skips_read_allowed("tools/allowed-skips.tsv")
  if (length(args) >= 1L) {
    results <- readRDS(args[[1L]])
  } else {
    Sys.setenv(HSQUARED_JULIA_TESTS = "true", NOT_CRAN = "true",
               HSQUARED_REQUIRE_BRIDGE = "true")
    if (!nzchar(Sys.getenv("HSQUARED_JULIA_PROJECT"))) {
      stop("HSQUARED_JULIA_PROJECT must be set in the environment for a live run.",
           call. = FALSE)
    }
    results <- testthat::test_local(".", reporter = "silent",
                                    stop_on_failure = FALSE, stop_on_warning = FALSE)
    save_to <- Sys.getenv("HSQUARED_SKIPS_SAVE")
    if (nzchar(save_to)) {
      saveRDS(results, save_to)
      cat("Saved results to", save_to, "\n")
    }
  }
  out <- skips_compare(skips_flatten(results), allowed)
  cn <- out$counts
  cat(sprintf("Expectations live: %d | failed: %d | errors: %d | skipped: %d | allowed entries: %d\n",
              cn[["live"]], cn[["failed"]], cn[["errors"]], cn[["skipped"]], nrow(allowed)))
  if (out$ok) {
    cat("OK: every skip is on the allowed list with the listed reason.\n")
    return(invisible(0L))
  }
  cat("FAIL:\n")
  cat(paste0("  - ", out$problems), sep = "\n")
  invisible(1L)
}

if (sys.nframe() == 0L) {
  status <- skips_main(commandArgs(trailingOnly = TRUE))
  quit(save = "no", status = status)
}
