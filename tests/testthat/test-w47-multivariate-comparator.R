# Synthetic BLUPF90 companion reports. No external program is needed.
hs_w47_report <- function() {
  data.frame(
    quantity = hs_blupf90_summary_required_quantities(),
    target = 0.5,
    estimate = 0.5,
    difference = 0,
    tolerance = 0.001,
    verdict = "pass"
  )
}

hs_w47_validate <- function(report, ...) {
  path <- withr::local_tempfile(fileext = ".csv")
  utils::write.csv(report, path, row.names = FALSE)
  parsed <- hs_read_blupf90_multivariate_summary(path)
  hs_validate_blupf90_multivariate_summary(parsed, ...)
}

test_that("BLUPF90 accepts absolute and signed errors at the inclusive bound", {
  report <- hs_w47_report()
  report$estimate[1:3] <- c(0.501, 0.499, 0.499)
  report$difference[1:3] <- c(0.001, 0.001, -0.001)
  report$tolerance[4] <- 0
  expect_true(hs_w47_validate(report)$ok)
})

test_that("BLUPF90 recomputes each required pass and checks its difference", {
  report <- hs_w47_report()
  report$estimate[1:4] <- c(999, 0.498, 0.5002, 0.500000000001)
  report$difference[1:4] <- c(0, -0.002, 0.0001, 1e-12)
  report$tolerance[4] <- 0
  result <- hs_w47_validate(report)
  expect_false(result$ok)
  expect_equal(result$out_of_tolerance_quantities, report$quantity[c(1, 2, 4)])
  expect_equal(
    result$inconsistent_difference_quantities,
    report$quantity[c(1, 3)]
  )
  expect_equal(result$n_failed, 0L)
  expect_false(hs_w47_validate(report[3, ], report$quantity[3])$ok)
  expect_false(hs_w47_validate(report[2, ], report$quantity[2])$ok)
})

test_that("BLUPF90 requires finite numbers and a nonnegative tolerance", {
  report <- hs_w47_report()
  report$target[1] <- NA_real_
  report$estimate[2] <- "malformed"
  report$difference[3] <- Inf
  report$tolerance[4:6] <- c(-1, Inf, NA)
  result <- hs_w47_validate(report)
  expect_false(result$ok)
  expect_equal(result$invalid_numeric_quantities, report$quantity[1:6])

  # read.csv can otherwise treat a whole column of FALSE as numeric zero.
  report <- hs_w47_report()
  report$difference <- "FALSE"
  expect_false(hs_w47_validate(report)$ok)
})

test_that("BLUPF90 needs one row per required quantity and retains verdicts", {
  report <- hs_w47_report()
  ambiguous <- data.frame(report, verdict = "failed", check.names = FALSE)
  expect_error(
    hs_w47_validate(ambiguous),
    "duplicate required columns: verdict"
  )
  duplicate <- hs_w47_validate(rbind(report, report[1, ]))
  expect_false(duplicate$ok)
  expect_equal(duplicate$duplicate_quantities, report$quantity[1])
  for (bad in list(character(), NA_character_, " ")) {
    expect_error(hs_w47_validate(report, bad), "non-empty quantity labels")
  }

  report$verdict[1:4] <- c("failed", "review", "unclear", "unknown")
  report$estimate[1:4] <- NA_real_
  result <- hs_w47_validate(report[-5, ])
  expect_false(result$ok)
  expect_equal(result$missing_quantities, report$quantity[5])
  expect_equal(result$failed_quantities, report$quantity[1])
  expect_equal(result$review_quantities, report$quantity[2:3])
  expect_equal(result$bad_verdict_values, "unknown")
  expect_length(result$invalid_numeric_quantities, 0L)
})

# Independent base-R check for the complete two-trait fixtures. Project out
# the shared fixed design, then diagonalise the relationship matrix on that
# subspace. Each independent contrast has covariance R + lambda[i] * G.
# No Julia estimates enter the optimisation. This is an internal reference,
# not an external BLUPF90 run or a general multivariate solver.
hs_w47_contrast_reml <- function(Y, X, K, diagonal) {
  Q <- qr.Q(qr(X), complete = TRUE)[, -seq_len(ncol(X))]
  eig <- eigen(crossprod(Q, K %*% Q), symmetric = TRUE)
  z <- crossprod(Q %*% eig$vectors, Y)
  lambda <- pmax(eig$values, 0)

  covariance <- function(par) {
    L <- diag(exp(par[1:2]))
    if (length(par) == 3L) {
      L[2, 1] <- par[3]
    }
    tcrossprod(L)
  }
  objective <- function(par) {
    R <- covariance(par[1:3])
    G <- covariance(par[-(1:3)])
    a <- R[1, 1] + lambda * G[1, 1]
    b <- R[1, 2] + lambda * G[1, 2]
    d <- R[2, 2] + lambda * G[2, 2]
    det <- a * d - b^2
    if (any(!is.finite(det)) || any(det <= 0)) {
      return(Inf)
    }
    quad <- d * z[, 1]^2 - 2 * b * z[, 1] * z[, 2] + a * z[, 2]^2
    sum(log(det) + quad / det) / 2
  }
  start <- numeric(if (diagonal) 5L else 6L)
  fit <- stats::optim(
    start,
    objective,
    method = "BFGS",
    control = list(reltol = 1e-12, ndeps = rep(1e-5, length(start)))
  )
  expect_identical(fit$convergence, 0L)
  # Restore Julia's REML constant, including log|X'X|/2 for each trait.
  list(
    G = covariance(fit$par[-(1:3)]),
    R = covariance(fit$par[1:3]),
    loglik = -fit$value - nrow(z) * log(2 * pi) -
      2 * sum(log(diag(chol(crossprod(X)))))
  )
}

test_that("REML contrasts recover Julia's full and diagonal G targets", {
  for (dir in c("phase4_multitrait_parity", "structured_covariance_parity")) {
    read <- function(file) {
      path <- testthat::test_path("fixtures", dir, paste0(file, ".csv"))
      utils::read.csv(path, stringsAsFactors = FALSE)
    }
    ped <- read("pedigree")
    names(ped)[1] <- "id"
    A <- hs_pin_numerator_relationship(ped)
    dat <- read("phenotypes")
    K <- A[dat$animal, dat$animal]
    Y <- as.matrix(dat[c("trait1", "trait2")])
    X <- cbind(1, dat$x)
    fit <- hs_w47_contrast_reml(Y, X, K, dir == "structured_covariance_parity")

    # The report order for each symmetric matrix is (11, 12, 22).
    pack <- function(M) M[upper.tri(M, diag = TRUE)]
    report <- hs_w47_report()
    report$target <- c(
      pack(as.matrix(read("expected_genetic_covariance")[-1])),
      pack(as.matrix(read("expected_residual_covariance")[-1])),
      read("expected_heritability")$h2
    )
    report$estimate <- c(
      pack(fit$G), pack(fit$R), diag(fit$G) / diag(fit$G + fit$R)
    )
    report$difference <- report$estimate - report$target
    expect_lt(max(abs(report$difference)), 1e-4)
    expect_true(hs_w47_validate(report)$ok)
    meta <- read("expected_metadata")
    target_ll <- as.numeric(meta$value[meta$key == "loglik"])
    expect_lt(abs(fit$loglik - target_ll), 1e-6)

    # Check the animal and trait ordering independently via GLS and BLUP.
    V <- fit$G %x% K + fit$R %x% diag(nrow(Y))
    design <- diag(2) %x% X
    W <- solve(V, design)
    beta <- solve(crossprod(design, W), crossprod(W, as.vector(Y)))
    u <- solve(V, as.vector(Y) - design %*% beta)
    ebv <- matrix((fit$G %x% A[, dat$animal]) %*% u, ncol = 2)
    target <- read("expected_ebv")
    expected <- as.matrix(target[match(ped$id, target$animal), -1])
    expected_beta <- as.matrix(read("expected_beta")[-1])
    expect_lt(max(abs(matrix(beta, 2) - expected_beta)), 1e-4)
    expect_lt(max(abs(ebv - expected)), 1e-4)
  }
})
