# gwas(genome_wide = TRUE) permutes records as if they were interchangeable, so
# it needs one record per animal and unrelated animals. Engine-free: the bridge
# is mocked as absent, so a call that passes the check stops at "requires Julia".

# `pedigree` is a list of c(id, sire, dam); `records` names the animal of each
# record, in record order.
relatives_fit <- function(pedigree, records, sigma_a2 = 1) {
  id <- vapply(pedigree, `[[`, character(1L), 1L)
  n <- length(records)
  hsquared:::hs_new_fit(
    spec = list(
      method = "REML",
      family = list(family = "gaussian", link = "identity"),
      target = "ai_reml"
    ),
    payload = list(
      y = as.numeric(seq_len(n)),
      X = matrix(1, n, 1),
      Z = Matrix::sparseMatrix(
        i = seq_len(n),
        j = match(records, id),
        x = 1,
        dims = c(n, length(id))
      ),
      pedigree = list(
        id = id,
        sire = vapply(pedigree, `[[`, character(1L), 2L),
        dam = vapply(pedigree, `[[`, character(1L), 3L)
      )
    ),
    result = list(
      variance_components = data.frame(
        component = c("animal", "residual"),
        estimate = c(sigma_a2, 1),
        stringsAsFactors = FALSE
      )
    )
  )
}

founder <- function(id) c(id, NA, NA)

genome_wide_message <- function(fit, markers = NULL) {
  testthat::local_mocked_bindings(
    hs_julia_bridge_available = function(...) FALSE,
    .package = "hsquared"
  )
  if (is.null(markers)) {
    ids <- fit$payload$pedigree$id
    markers <- matrix(0, length(ids), 2L, dimnames = list(ids, NULL))
  }
  tryCatch(
    gwas(fit, markers, method = "single", genome_wide = TRUE),
    error = conditionMessage
  )
}

related_message <- function(x, y) {
  paste0(
    "`genome_wide = TRUE` needs one record per animal and unrelated animals. ",
    "Animals `",
    x,
    "` and `",
    y,
    "` are related in the pedigree. ",
    "The permutation test treats records as interchangeable, so with related ",
    "animals it reports too many false positives. Use `method = \"mixed\"` and ",
    "read its `bonferroni_p` column instead."
  )
}

repeated_message <- function(x) {
  paste0(
    "`genome_wide = TRUE` needs one record per animal and unrelated animals. ",
    "Animal `",
    x,
    "` has more than one record. ",
    "The permutation test treats records as interchangeable, so with repeated ",
    "records it reports too many false positives. Use `method = \"mixed\"` and ",
    "read its `bonferroni_p` column instead."
  )
}

expect_allowed <- function(fit) {
  expect_match(genome_wide_message(fit), "requires Julia", fixed = TRUE)
}

full_sibs <- list(
  founder("s"),
  founder("d"),
  c("o1", "s", "d"),
  c("o2", "s", "d")
)

test_that("genome_wide refuses full sibs and half sibs", {
  expect_identical(
    genome_wide_message(relatives_fit(full_sibs, c("o1", "o2"))),
    related_message("o1", "o2")
  )
  half_sire <- list(
    founder("s"),
    founder("d1"),
    founder("d2"),
    c("o1", "s", "d1"),
    c("o2", "s", "d2")
  )
  expect_identical(
    genome_wide_message(relatives_fit(half_sire, c("o1", "o2"))),
    related_message("o1", "o2")
  )
  half_dam <- list(
    founder("d"),
    c("o1", NA, "d"),
    c("o2", "0", "d")
  )
  expect_identical(
    genome_wide_message(relatives_fit(half_dam, c("o1", "o2"))),
    related_message("o1", "o2")
  )
})

test_that("genome_wide refuses a recorded parent and offspring, or grandparent", {
  expect_identical(
    genome_wide_message(relatives_fit(full_sibs, c("s", "o1"))),
    related_message("s", "o1")
  )
  expect_identical(
    genome_wide_message(relatives_fit(full_sibs, c("o1", "d"))),
    related_message("o1", "d")
  )
  three_generations <- list(
    founder("g"),
    c("p", "g", NA),
    c("o", "p", NA)
  )
  expect_identical(
    genome_wide_message(relatives_fit(three_generations, c("g", "o"))),
    related_message("g", "o")
  )
})

test_that("genome_wide refuses animals related only through unrecorded ancestors", {
  cousins <- list(
    founder("g"),
    c("p1", "g", NA),
    c("p2", NA, "g"),
    c("c1", "p1", NA),
    c("c2", NA, "p2")
  )
  expect_identical(
    genome_wide_message(relatives_fit(cousins, c("c1", "c2"))),
    related_message("c1", "c2")
  )
})

test_that("genome_wide refuses repeated records, and checks them first", {
  unrelated <- list(founder("a"), founder("b"))
  expect_identical(
    genome_wide_message(relatives_fit(unrelated, c("a", "b", "b", "a"))),
    repeated_message("b")
  )
  expect_identical(
    genome_wide_message(relatives_fit(full_sibs, c("o1", "o2", "o2"))),
    repeated_message("o2")
  )
})

test_that("genome_wide finds parents listed after their offspring", {
  late <- list(
    c("c1", "p1", NA),
    c("c2", "p2", NA),
    c("p1", "g", NA),
    c("p2", "g", NA),
    founder("g")
  )
  expect_identical(
    genome_wide_message(relatives_fit(late, c("c1", "c2"))),
    related_message("c1", "c2")
  )
})

test_that("genome_wide names the first related pair in record order", {
  # the pair is closed by the earliest possible record: (b, c), not (a, d)
  two_pairs <- list(
    founder("s1"),
    founder("s2"),
    c("a", "s1", NA),
    c("b", "s2", NA),
    c("c", "s2", NA),
    c("d", "s1", NA)
  )
  expect_identical(
    genome_wide_message(relatives_fit(two_pairs, c("a", "b", "c", "d"))),
    related_message("b", "c")
  )
  # a record related to several earlier ones is paired with the earliest
  trio <- list(founder("s"), founder("d"), c("o", "s", "d"))
  expect_identical(
    genome_wide_message(relatives_fit(trio, c("d", "s", "o"))),
    related_message("d", "o")
  )
})

test_that("genome_wide refuses relatives whatever the estimated animal variance", {
  for (sigma_a2 in c(0, 1e-12, 10)) {
    expect_identical(
      genome_wide_message(
        relatives_fit(full_sibs, c("o1", "o2"), sigma_a2 = sigma_a2)
      ),
      related_message("o1", "o2")
    )
  }
})

test_that("genome_wide refuses relatives before looking at the markers", {
  fit <- relatives_fit(full_sibs, c("o1", "o2"))
  expect_identical(
    genome_wide_message(fit, markers = matrix(NA_real_, 1L, 1L)),
    related_message("o1", "o2")
  )
  # the intercept-only check still comes first
  fit$payload$X <- cbind(1, c(0, 1))
  expect_match(genome_wide_message(fit), "intercept-only", fixed = TRUE)
})

test_that("genome_wide allows unrelated animals, whatever the unknown-parent code", {
  # NA, "0" and "" are unknown parents, not a shared one
  codes <- list(
    c("a", NA, NA),
    c("b", "0", "0"),
    c("c", "0", "0"),
    c("d", "", ""),
    c("e", "", "")
  )
  expect_allowed(relatives_fit(codes, c("a", "b", "c", "d", "e")))
})

test_that("genome_wide allows unrelated animals with unrecorded relatives", {
  families <- list(
    founder("s1"),
    founder("d1"),
    founder("s2"),
    founder("d2"),
    c("o1", "s1", "d1"),
    c("o1_sib", "s1", "d1"),
    c("o2", "s2", "d2"),
    # a common unrecorded offspring does not make its parents related
    c("grandchild", "o1", "o2")
  )
  expect_allowed(relatives_fit(families, c("o1", "o2")))
  # an inbred animal reaches one ancestor twice and is related to nobody else
  inbred <- list(
    founder("g"),
    c("p1", "g", NA),
    c("p2", "g", NA),
    c("x", "p1", "p2"),
    founder("y")
  )
  expect_allowed(relatives_fit(inbred, c("x", "y")))
})

test_that("mixed, loco and plain single still run on related animals", {
  testthat::local_mocked_bindings(
    hs_julia_bridge_available = function(...) FALSE,
    .package = "hsquared"
  )
  fit <- relatives_fit(full_sibs, c("o1", "o2"))
  markers <- matrix(
    0,
    4L,
    2L,
    dimnames = list(c("s", "d", "o1", "o2"), NULL)
  )
  expect_error(gwas(fit, markers), "requires Julia")
  expect_error(gwas(fit, markers, method = "single"), "requires Julia")
  expect_error(
    gwas(fit, markers, method = "loco", marker_groups = c("a", "b")),
    "requires Julia"
  )
})

test_that("the printed genome-wide result states the limit of the calibration", {
  scan <- hsquared:::hs_normalize_gwas_result(
    list(
      marker_ids = "m1",
      effects = 0.3,
      standard_errors = 0.1,
      z_scores = 3,
      chisq = 9,
      p_values = 0.0027,
      bonferroni = 0.0027,
      bh = 0.0027,
      lod = 9 / (2 * log(10))
    ),
    method = "single"
  )
  scan$genome_wide_p <- 0.01
  lines <- utils::capture.output(print(scan))
  text <- gsub(" +", " ", paste(lines, collapse = " "))
  expect_match(
    text,
    "for unrelated animals with one record each, as far as the pedigree shows",
    fixed = TRUE
  )
  expect_match(
    text,
    "Relatives missing from the pedigree are not detected.",
    fixed = TRUE
  )
  expect_true(all(nchar(lines[grepl("^ ", lines)]) <= 78L))

  # the plain single scan points to genome_wide = TRUE with the same limit
  scan$genome_wide_p <- NULL
  lines <- utils::capture.output(print(scan))
  text <- gsub(" +", " ", paste(lines, collapse = " "))
  expect_match(
    text,
    "`genome_wide_p` column, for unrelated animals with one record each.",
    fixed = TRUE
  )
  expect_true(all(nchar(lines[grepl("^ ", lines)]) <= 78L))
})
