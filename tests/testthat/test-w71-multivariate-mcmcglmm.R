# The agreement calculations must run without MCMCglmm, coda or Julia.
w71_script <- testthat::test_path("..", "..", "inst", "tools", "multivariate_mcmcglmm.R")
if (!file.exists(w71_script)) {
  w71_script <- system.file("tools", "multivariate_mcmcglmm.R", package = "hsquared")
}
source(w71_script, local = TRUE)
w71_fixture <- testthat::test_path("fixtures", "phase4_multitrait_parity")

# Construct the numerator relationship matrix by tabular recursion, independently
# of the inverseA() matrix that the live probe gets from MCMCglmm.
w71_precision <- function(ped) {
  ids <- as.character(ped$animal)
  A <- matrix(0, length(ids), length(ids), dimnames = list(ids, ids))
  for (i in seq_along(ids)) {
    s <- as.character(ped$sire[i])
    d <- as.character(ped$dam[i])
    if (!is.na(s)) A[i, ] <- A[i, ] + A[s, ] / 2
    if (!is.na(d)) A[i, ] <- A[i, ] + A[d, ] / 2
    A[, i] <- A[i, ]
    A[i, i] <- 1 + if (is.na(s) || is.na(d)) 0 else A[s, d] / 2
  }
  solve(A)
}

w71_chain <- function(ref) {
  # Off-diagonals vary in sign. Averaging before standardising changes both
  # h2 and correlations. The second trait has a different variance profile.
  vcv <- rbind(
    c(1, -1, -1, 4, 1, 0.2, 0.2, 1),
    c(9,  3,  3, 4, 1, 0.8, 0.8, 4)
  )
  colnames(vcv) <- paste0(
    c("traittrait1:traittrait1.", "traittrait2:traittrait1.",
      "traittrait1:traittrait2.", "traittrait2:traittrait2."),
    rep(c("animal", "units"), each = 4)
  )
  # Build in interleaved animal order, unlike the actual chain.
  ebv <- as.vector(t(ref$ebv))
  b <- c(4, 7, 0.5, -0.25, ebv)
  sol <- rbind(b - 0.1, b + 0.1)
  colnames(sol) <- c(
    "traittrait1", "traittrait2", "traittrait1:x", "traittrait2:x",
    paste0("traittrait", 1:2, ".animal.", rep(rownames(ref$ebv), each = 2))
  )
  list(VCV = vcv, Sol = sol)
}

test_that("posterior h2 and correlations are transformed within each draw", {
  ref <- mv_read_agreement(w71_fixture)
  post <- mv_posterior(ref, w71_chain(ref))
  expect_equal(unname(post$draws[, "h2_trait1"]), c(0.5, 0.9))
  expect_equal(post$mean[["h2_trait1"]], 0.7)
  expect_equal(post$mean[["h2_trait2"]], 0.65)
  expect_false(isTRUE(all.equal(post$mean[["h2_trait1"]], 5 / 6)))
  expect_equal(unname(post$draws[, "cor_G"]), c(-0.5, 0.5))
  expect_equal(post$mean[["cor_G"]], 0)
  expect_equal(post$mean[["cor_R"]], 0.3)
  expect_equal(post$mean[["beta_trait1_x"]], 0.5)
  expect_equal(post$mean[["beta_trait2_Intercept"]], 7)
  expect_equal(post$ebv, ref$ebv)
  expect_equal(unname(post$ebv_cor), c(1, 1))
  expect_identical(names(post$target), colnames(post$draws))
  expect_identical(names(post$mean), colnames(post$draws))
  expect_length(post$target, 16)
  expect_equal(post$target[["cor_G"]], 0.277124187186093)
  expect_equal(post$target[["cor_R"]], 0.00199352595641133)
  expect_equal(post$target[["h2_trait1"]], 0.69643480290677)
})

test_that("chain column order, animal IDs and interval labels control the comparison", {
  ref <- mv_read_agreement(w71_fixture)
  chain <- w71_chain(ref)
  post <- mv_posterior(ref, chain)
  flipped <- lapply(chain, function(x) x[, rev(seq_len(ncol(x)))])
  expect_equal(mv_posterior(ref, flipped), post)

  limits <- cbind(lower = post$target, upper = post$target + 0.1)
  limits["cor_R", ] <- c(0.1, 0.2)
  checks <- mv_hpd_checks(post$target, limits[16:1, c("upper", "lower")])
  expect_identical(names(checks)[!checks], "cor_R")
  expect_true(checks[["G0_21"]])
  expect_error(mv_hpd_checks(post$target, limits[-1, ]), "interval")
  limits[1, 1] <- Inf
  expect_error(mv_hpd_checks(post$target, limits), "interval")
  limits[1, ] <- c(1, 0)
  expect_error(mv_hpd_checks(post$target, limits), "interval")
})

test_that("incorrect or meaningless chains cannot produce agreement", {
  ref <- mv_read_agreement(w71_fixture)
  chain <- w71_chain(ref)
  for (part in names(chain)) {
    bad <- chain
    bad[[part]][1, 1] <- NaN
    expect_error(mv_posterior(ref, bad), "finite")
    bad <- chain
    colnames(bad[[part]])[2] <- colnames(bad[[part]])[1]
    expect_error(mv_posterior(ref, bad), part)
    bad[[part]] <- chain[[part]][, -ncol(chain[[part]])]
    expect_error(mv_posterior(ref, bad), part)
  }
  bad <- chain
  bad$Sol <- rbind(chain$Sol, chain$Sol)
  expect_error(mv_posterior(ref, bad), "draw")
  bad <- chain
  attr(bad$Sol, "mcpar") <- c(1, 3, 2)
  attr(bad$VCV, "mcpar") <- c(2, 4, 2)
  expect_error(mv_posterior(ref, bad), "draw")
  bad <- chain
  bad$VCV[2, 1] <- 0
  expect_error(mv_posterior(ref, bad), "positive")
  bad <- chain
  bad$VCV[2, 6] <- -0.8
  expect_error(mv_posterior(ref, bad), "symmetric")
  bad <- chain
  bad$VCV[1, 2:3] <- 3
  expect_error(mv_posterior(ref, bad), "positive")
  bad <- chain
  bad$Sol[, 5:ncol(bad$Sol)] <- 1
  expect_error(mv_posterior(ref, bad), "constant")
})

test_that("changes in units preserve h2 and correlation, even at extreme scales", {
  ref <- mv_read_agreement(w71_fixture)
  chain <- w71_chain(ref)
  scaled <- chain
  scaled$VCV[1, ] <- scaled$VCV[1, ] * 1e-100
  scaled$VCV[2, ] <- scaled$VCV[2, ] * 1.9e307
  fields <- c("h2_trait1", "h2_trait2", "cor_G", "cor_R")
  expect_equal(
    mv_posterior(ref, scaled)$draws[, fields],
    mv_posterior(ref, chain)$draws[, fields]
  )
  scaled$VCV[1, 3] <- -scaled$VCV[1, 3]
  expect_error(mv_posterior(ref, scaled), "symmetric")
})

test_that("a Henderson solve and one REML moment update reproduce Julia's target", {
  ref <- mv_read_agreement(w71_fixture)
  Q <- w71_precision(ref$ped)
  errors <- mv_check_reml(ref, Q)
  expect_lt(errors[["loglik"]], 1e-8)
  expect_lt(errors[["beta"]], 1e-8)
  expect_lt(errors[["ebv"]], 1e-8)
  expect_lt(errors[["G0"]], 1e-4)
  expect_lt(errors[["R0"]], 1e-4)

  # inverseA() supplies row labels only. A doubly named matrix can have
  # independently permuted rows and columns.
  perm <- rev(seq_len(nrow(Q)))
  expect_equal(mv_check_reml(ref, Q[perm, ]), errors)
  reordered <- Q[perm, perm]
  colnames(reordered) <- NULL
  expect_equal(mv_check_reml(ref, reordered), errors)
  ref$phe <- ref$phe[nrow(ref$phe):1, ]
  expect_lt(max(abs(mv_check_reml(ref, Q) - errors)), 1e-10)
  expect_error(mv_check_reml(ref, unname(Q)), "animal")
  expect_error(mv_check_reml(ref, Q[-1, -1]), "animal")
  Q[1, 2] <- Q[1, 2] + 0.1
  expect_error(mv_check_reml(ref, Q), "symmetric")
})

test_that("the conditional check rejects stale solutions and nonstationary covariances", {
  ref <- mv_read_agreement(w71_fixture)
  Q <- w71_precision(ref$ped)
  for (field in c("beta", "ebv", "loglik")) {
    bad <- ref
    bad[[field]][1] <- bad[[field]][1] + 0.01
    expect_error(mv_check_reml(bad, Q), field)
  }
  bad <- ref
  bad$G0 <- 2 * ref$G0
  bad$R0 <- 2 * ref$R0
  # Uniform scaling preserves the solutions, but not REML stationarity.
  expect_error(mv_check_reml(bad, Q), "G0.*R0")
  bad <- ref
  bad$phe$trait2[1] <- bad$phe$trait2[1] + 1
  expect_error(mv_check_reml(bad, Q), "ebv")
})

test_that("fixture labels survive independent file permutations and bad targets fail", {
  ref <- mv_read_agreement(w71_fixture)
  folder <- tempfile()
  dir.create(folder)
  on.exit(unlink(folder, recursive = TRUE), add = TRUE)
  files <- list.files(w71_fixture, pattern = "[.]csv$", full.names = TRUE)
  file.copy(files, folder)
  change <- function(name, fun) {
    file <- paste0(name, ".csv")
    original <- read.csv(file.path(w71_fixture, file))
    write.csv(fun(original), file.path(folder, file), row.names = FALSE)
  }
  for (f in c("genetic_covariance", "residual_covariance", "beta", "ebv")) {
    change(paste0("expected_", f), function(d) d[nrow(d):1, c(1, 3, 2)])
  }
  change("expected_heritability", function(d) d[2:1, ])
  expect_equal(mv_read_agreement(folder), ref)
  change("expected_metadata", function(d) {
    d$value[d$key == "genetic_correlation_trait1_trait2"] <- "0.15"
    d
  })
  expect_error(mv_read_agreement(folder), "correlations")
  change("expected_metadata", identity)
  changes <- list(
    expected_heritability = function(d) transform(d, h2 = rev(h2)),
    expected_beta = function(d) transform(d, effect = "x"),
    expected_genetic_covariance = function(d) transform(d, trait = "other"),
    expected_residual_covariance = function(d) transform(d, trait1 = -trait1),
    expected_ebv = function(d) transform(d, animal = "unknown"),
    phenotypes = function(d) transform(d, animal = "unknown"),
    pedigree = function(d) transform(d, animal = "f1"),
    expected_metadata = function(d) transform(d, value = replace(value, key == "converged", "false"))
  )
  for (name in names(changes)) {
    change(name, changes[[name]])
    expect_error(mv_read_agreement(folder), info = name)
    change(name, identity)
  }

  # CSV type inference must not turn animal labels into numeric row indices.
  ids <- as.character(ref$ped$animal)
  new_ids <- sprintf("%03d", seq_along(ids))
  for (file in c("pedigree", "phenotypes", "expected_ebv")) {
    change(file, function(d) {
      for (key in intersect(names(d), c("animal", "sire", "dam"))) {
        d[[key]] <- ifelse(d[[key]] == "0", "0", new_ids[match(d[[key]], ids)])
      }
      d
    })
  }
  renamed <- mv_read_agreement(folder)
  expect_identical(rownames(renamed$ebv), new_ids)
  expect_equal(mv_check_reml(renamed, w71_precision(renamed$ped)),
               mv_check_reml(ref, w71_precision(ref$ped)))
})
