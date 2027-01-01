# Exercise result alignment without requiring BLUPF90 on a test machine.
w61_compare <- function(
  path,
  ...,
  fixture = testthat::test_path("fixtures", "phase4_multitrait_parity")
) {
  file <- file.path("comparator-scripts", "blupf90", "compare-multivariate-animal.R")
  script <- testthat::test_path("..", "..", "inst", file)
  if (!file.exists(script)) {
    script <- system.file(file, package = "hsquared", mustWork = TRUE)
  }
  env <- new.env(parent = baseenv())
  sys.source(script, envir = env)
  env$compare_multivariate_animal(path, fixture, ...)
}

w61_write <- function(data, path, name, header = NULL) {
  file <- file.path(path, name)
  if (!is.null(header)) writeLines(header, file)
  utils::write.table(data, file, append = !is.null(header), quote = FALSE,
                     row.names = FALSE, col.names = FALSE)
}

w61_outputs <- function(path, renumbered = TRUE) {
  read_target <- function(file) {
    utils::read.csv(testthat::test_path("fixtures", "phase4_multitrait_parity", file))
  }
  bv <- read_target("expected_ebv.csv")
  b <- read_target("expected_beta.csv")
  n <- nrow(bv)
  codes <- seq_len(n)
  map <- data.frame(animal = bv$animal, code = codes)
  utils::write.csv(map[n:1, ], file.path(path, "animal_id_map.csv"), row.names = FALSE)

  # Independently permute final levels, pedigree rows and solution rows.
  level <- if (renumbered) c(3:n, 1:2) else codes
  if (renumbered) {
    ren <- cbind(level, matrix(0L, n, 8L), codes)
    w61_write(ren[order(-level), ], path, "renadd03.ped")
  }
  sol <- data.frame(
    trait = rep(1:2, n + 2L),
    effect = rep(c(1, 2, rep(3, n)), each = 2),
    level = rep(c(1, 1, level), each = 2),
    value = c(t(as.matrix(b[-1])), t(as.matrix(bv[-1])))
  )
  sol <- sol[order(sol$trait, -sol$level), ]
  w61_write(sol, path, "solutions", "trait/effect level solution")

  # BLUPF90+ 2.60 prints five significant figures in blupf90.log.
  log <- c(
    " BLUPF90+ ver. 2.60", " In round   7 convergence =  0.957959962809E-12",
    " delta convergence =  0.152971778249E-06",
    "Genetic variance(s) for effect  3", "0.60362 0.11195", "0.11195 0.27036",
    "Residual variance(s)", "0.26311 0.30622E-03", "0.30622E-03 0.90660E-01"
  )
  writeLines(log, file.path(path, "blupf90.log"))
  list(log = log, sol = sol, map = map)
}

test_that("both BLUPF90 routes align all fixed effects and EBVs by key", {
  for (renumbered in c(TRUE, FALSE)) {
    path <- withr::local_tempdir()
    w61_outputs(path, renumbered)
    result <- w61_compare(path, renumbered = renumbered)
    tab <- result$summary
    expect_identical(result$rounds, 7L)
    expect_lt(result$convergence, 1e-10)
    expect_match(result$version, "2.60", fixed = TRUE)
    expect_identical(names(tab), c(
      "quantity", "target", "estimate", "difference", "tolerance", "verdict"
    ))
    expect_equal(nrow(tab), 54L)
    expect_equal(anyDuplicated(tab$quantity), 0L)
    expect_true(all(tab$verdict == "pass"))
    expect_equal(tab$estimate[tab$quantity == "h2 trait 2"],
                 0.27036 / (0.27036 + 0.090660))
    expect_equal(tab$estimate[tab$quantity == "EBV a9 trait 1"], -1.05187096224527)
    expect_equal(tab$estimate[tab$quantity == "EBV correlation trait 2"], 1)
  }
})

test_that("diagonal fits and shifted breeding values cannot pass on correlation", {
  path <- withr::local_tempdir()
  mock <- w61_outputs(path)
  writeLines(sub("0.30622E-03", "0", mock$log, fixed = TRUE),
             file.path(path, "blupf90.log"))
  sol <- mock$sol
  affected <- sol$effect == 3 & sol$trait == 1
  sol$value[affected] <- sol$value[affected] + 0.05
  sol$value[sol$effect == 2 & sol$trait == 2] <- 0
  w61_write(sol, path, "solutions", "trait/effect level solution")
  tab <- w61_compare(path)$summary
  bad <- tab$quantity[tab$verdict == "fail"]
  expect_true("R[1,2]" %in% bad)
  expect_true("x trait 2" %in% bad)
  expect_equal(sum(startsWith(bad, "EBV ")), 20L)
  expect_false("EBV correlation trait 1" %in% bad)
})

test_that("unconverged, ambiguous or incomplete outputs cannot become evidence", {
  path <- withr::local_tempdir()
  mock <- w61_outputs(path)
  log <- file.path(path, "blupf90.log")
  writeLines(sub("E-12", "E-01", mock$log), log)
  expect_error(w61_compare(path), "convergence")
  writeLines(mock$log[-2], log)
  expect_error(w61_compare(path), "convergence")
  writeLines(c(mock$log, mock$log), log)
  expect_error(w61_compare(path), "multiple|exactly one")
  writeLines(mock$log[-9], log)
  expect_error(w61_compare(path), "Residual")
  writeLines(replace(mock$log, 5, "0.60362 0"), log)
  expect_error(w61_compare(path), "symmetric")
  writeLines(mock$log, log)
  for (sol in list(mock$sol[-1, ], rbind(mock$sol, mock$sol[1, ]),
                   transform(mock$sol, value = Inf))) {
    w61_write(sol, path, "solutions", "trait/effect level solution")
    expect_error(w61_compare(path), "solutions")
  }
  w61_write(mock$sol, path, "solutions", "trait/effect level solution")
  map <- transform(mock$map, code = 1)
  utils::write.csv(map, file.path(path, "animal_id_map.csv"), row.names = FALSE)
  expect_error(w61_compare(path), "animal_id_map")
  utils::write.csv(mock$map, file.path(path, "animal_id_map.csv"), row.names = FALSE)
  w61_write(matrix(1, 20, 10), path, "renadd03.ped")
  expect_error(w61_compare(path), "renadd03")
})

test_that("comparison checks both triangles even when the reported entries match", {
  path <- withr::local_tempdir()
  w61_outputs(path)
  fixture <- withr::local_tempdir()
  src <- testthat::test_path("fixtures", "phase4_multitrait_parity")
  files <- list.files(src, "^expected_.*[.]csv$", full.names = TRUE)
  stopifnot(all(file.copy(files, fixture)))
  for (type in c("genetic", "residual")) {
    name <- paste0("expected_", type, "_covariance.csv")
    mat <- utils::read.csv(file.path(src, name))
    mat[2, "trait1"] <- NA
    utils::write.csv(mat, file.path(fixture, name), row.names = FALSE)
    expect_error(w61_compare(path, fixture = fixture), "covariance")
    file.copy(file.path(src, name), fixture, overwrite = TRUE)
  }
})
