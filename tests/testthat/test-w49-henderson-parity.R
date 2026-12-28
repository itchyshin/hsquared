# Use Mrode 3.1's pedigree and supplied variances. Only the sex model
# has published EBVs. The zero-mean model has a separate marginal check.
w49_mme_inputs <- function(fixture, X) {
  ped <- fixture$pedigree
  list(
    y = fixture$data$WWG,
    X = X,
    Z = diag(nrow(ped))[match(fixture$data$id, ped$id), , drop = FALSE],
    Ainv = fixture$expected$Ainv,
    sigma_a2 = fixture$sigma_a2,
    sigma_e2 = fixture$sigma_e2
  )
}

w49_mme <- function(inputs, ids) {
  do.call(hsquared:::hs_solve_henderson_mme_reference, c(inputs, list(ids = ids)))
}

w49_likelihood <- function(inputs, method) {
  do.call(hsquared:::hs_gaussian_loglik_reference, c(inputs, list(method = method)))
}

test_that("no fixed terms retain all animals and give the marginal ML density", {
  f <- hsquared:::hs_mrode_example_3_1_fixture()
  a <- w49_mme_inputs(f, stats::model.matrix(~ 0, f$data))
  # Conditional multivariate normal, independent of the mixed equations.
  G <- a$sigma_a2 * solve(a$Ainv)
  C <- G %*% t(a$Z)
  V <- a$Z %*% C + a$sigma_e2 * diag(length(a$y))
  ebv <- drop(C %*% solve(V, a$y))
  pev <- diag(G - C %*% solve(V, t(C)))
  rel <- 1 - pev / diag(G)
  ll <- -0.5 * (length(a$y) * log(2 * pi) +
    as.numeric(determinant(V, logarithm = TRUE)$modulus) +
    drop(crossprod(a$y, solve(V, a$y))))

  for (method in c("ML", "REML")) {
    likelihood <- w49_likelihood(a, method)
    expect_equal(likelihood$loglik, ll, tolerance = 1e-11)
    expect_length(likelihood$beta, 0L)
  }
  design <- a[names(a) != "y"]
  actual_pev <- do.call(hsquared:::hs_henderson_pev_reference, design)
  actual_rel <- do.call(hsquared:::hs_henderson_reliability_reference, design)
  expect_equal(unname(actual_pev), unname(pev))
  expect_equal(unname(actual_rel), unname(rel))
  fit <- w49_mme(a, f$pedigree$id)
  expect_length(fit$fixed_effects, 0L)
  expect_identical(fit$breeding_values$id, f$pedigree$id)
  expect_equal(fit$breeding_values$value, unname(ebv), tolerance = 1e-11)
  expect_equal(fit$prediction_error_variance$value, unname(pev), tolerance = 1e-11)
  expect_equal(fit$reliability$value, unname(rel), tolerance = 1e-11)
  expect_equal(fit$fitted$.fitted, drop(a$Z %*% ebv), tolerance = 1e-11)
})

test_that("fixed-effect units change beta and the REML determinant only", {
  f <- hsquared:::hs_mrode_example_3_1_fixture()
  a <- w49_mme_inputs(f, stats::model.matrix(~ sex, f$data))
  base <- w49_mme(a, f$pedigree$id)
  published <- unname(f$expected$breeding_values)
  expect_equal(base$breeding_values$value, published, tolerance = 1e-6)
  for (unit in c(1e-10, -1e10, 1e-160, 1e160)) {
    scaled <- a
    scaled$X[, 2] <- unit * a$X[, 2]
    for (method in c("ML", "REML")) {
      ll <- w49_likelihood(scaled, method)
      shift <- if (method == "REML") log(abs(unit)) else 0
      expect_equal(ll$loglik + shift, w49_likelihood(a, method)$loglik, tolerance = 1e-10)
      expect_equal(ll$beta * c(1, unit), unname(base$fixed_effects), tolerance = 1e-10)
    }
    result <- w49_mme(scaled, f$pedigree$id)
    expect_equal(result$fixed_effects * c(1, unit), base$fixed_effects, tolerance = 1e-10)
    for (field in c("breeding_values", "fitted", "prediction_error_variance", "reliability")) {
      expect_equal(result[[field]], base[[field]], tolerance = 1e-10)
    }
  }
})

test_that("prediction variance and heritability survive extreme common scales", {
  for (variance in c(1e-310, 1e308)) {
    result <- hsquared:::hs_solve_henderson_mme_reference(
      1, matrix(numeric(), 1, 0), matrix(1), matrix(1), variance, variance, "a"
    )
    expect_equal(result$breeding_values$value, 0.5)
    expect_equal(result$prediction_error_variance$value / variance, 0.5)
    expect_equal(result$reliability$value, 0.5)
    expect_equal(result$heritability, 0.5)
  }
})

test_that("the full inverse is returned on the caller's coefficient scale", {
  f <- hsquared:::hs_mrode_example_3_1_fixture()
  a <- w49_mme_inputs(f, stats::model.matrix(~ sex, f$data))
  colnames(a$Z) <- f$pedigree$id
  lhs <- crossprod(cbind(a$X, a$Z)) / a$sigma_e2
  animals <- ncol(a$X) + seq_len(ncol(a$Z))
  lhs[animals, animals] <- lhs[animals, animals] + a$Ainv / a$sigma_a2
  a$X[, 2] <- a$X[, 2] * 1e10
  inverse <- do.call(hsquared:::hs_henderson_mme_inverse_reference, a[names(a) != "y"])
  units <- rep(1, ncol(lhs))
  units[2] <- 1e10
  expect_equal(inverse * outer(units, units), solve(lhs), tolerance = 1e-10)
})

test_that("a bad triangle in the relationship precision cannot pass unnoticed", {
  f <- hsquared:::hs_mrode_example_3_1_fixture()
  a <- w49_mme_inputs(f, stats::model.matrix(~ sex, f$data))
  a$Ainv[2, 1] <- a$Ainv[2, 1] + 0.1
  expect_error(w49_mme(a, f$pedigree$id), "Ainv.*symmetric")
  expect_identical(w49_likelihood(a, "REML")$loglik, -Inf)
})

test_that("genuine aliasing and invalid supplied variances still fail", {
  f <- hsquared:::hs_mrode_example_3_1_fixture()
  a <- w49_mme_inputs(f, matrix(1, nrow(f$data), 2))
  for (method in c("ML", "REML")) {
    expect_identical(w49_likelihood(a, method)$loglik, -Inf)
  }
  expect_error(w49_mme(a, f$pedigree$id), "rank|singular")
  a$X <- a$X[, 1, drop = FALSE]
  for (key in c("sigma_a2", "sigma_e2")) {
    for (value in c(Inf, NA_real_, NaN)) {
      bad <- a
      bad[[key]] <- value
      expect_error(w49_mme(bad, f$pedigree$id), key)
    }
  }
})

test_that("supplied variances agree with Julia for empty and rescaled designs", {
  hs_require_bridge("Wave 49 Henderson parity")
  f <- hsquared:::hs_mrode_example_3_1_fixture()
  ped <- f$pedigree
  dat <- transform(f$data, y = WWG, x = 1e10 * (sex == "male"))
  for (fixed in list(~ 0, ~ x)) {
    a <- w49_mme_inputs(f, stats::model.matrix(fixed, dat))
    reference <- w49_mme(a, ped$id)
    # Bypass the R bridge for the ML and REML checks. Henderson itself
    # returns fitted values and uncertainty, but no likelihood.
    hs_pin_julia_assign(ped, dat, fixed)
    for (method in c("ML", "REML")) {
      direct <- JuliaCall::julia_eval(sprintf(
        paste0(
          "let spec = HSquared.animal_model_spec(hsq_pin_y, hsq_pin_X, ",
          "hsq_pin_Z, hsq_pin_Ainv; ids = hsq_pin_ped.ids, method = :%s); ",
          "HSquared.gaussian_loglik(spec, 20.0, 40.0; method = :%s).loglik end"
        ),
        method, method
      ))
      expect_equal(w49_likelihood(a, method)$loglik, direct, tolerance = 1e-10)
    }
    formula <- if (ncol(a$X)) {
      y ~ x + animal(1 | id, pedigree = ped)
    } else {
      y ~ 0 + animal(1 | id, pedigree = ped)
    }
    # Reverse the documented component order to exercise named marshalling.
    control <- hs_control("julia", engine_control = list(
      target = "henderson_mme",
      variance_components = list(sigma_e2 = 40, sigma_a2 = 20)
    ))
    fit <- hsquared(formula, data = dat, control = control)
    expect_equal(fitted(fit), reference$fitted$.fitted, tolerance = 1e-10)
    expect_equal(breeding_values(fit), reference$breeding_values, tolerance = 1e-10)
    expect_equal(
      prediction_error_variance(fit),
      reference$prediction_error_variance,
      tolerance = 1e-10
    )
    expect_equal(reliability(fit), reference$reliability, tolerance = 1e-10)
    expect_equal(accuracy(fit)$value, sqrt(reference$reliability$value), tolerance = 1e-10)
  }
})

test_that("reliability uses each animal's own prior variance [live]", {
  hs_require_bridge("Wave 49 inbred pedigree")
  ped <- hs_pin_pedigree()
  A <- hs_pin_numerator_relationship(ped)
  expect_true(any(diag(A) > 1))
  dat <- utils::read.csv(testthat::test_path(
    "fixtures", "animal_model_engine_parity", "phenotypes.csv"
  ))
  # Reverse the records and leave three pedigree animals unobserved.
  dat <- dat[nrow(dat):4, ]
  Z <- diag(nrow(A))[match(dat$id, ped$id), , drop = FALSE]
  reference <- hsquared:::hs_solve_henderson_mme_reference(
    dat$y, stats::model.matrix(~ sex, dat), Z, solve(A), 5, 2, ped$id
  )
  fit <- hsquared(
    y ~ sex + animal(1 | id, pedigree = ped),
    data = dat,
    control = hs_control("julia", engine_control = list(
      target = "henderson_mme",
      variance_components = c(sigma_a2 = 5, sigma_e2 = 2)
    ))
  )
  expect_equal(reliability(fit), reference$reliability, tolerance = 1e-10)
  expect_equal(
    reliability(fit)$value,
    unname(1 - prediction_error_variance(fit)$value / (5 * diag(A))),
    tolerance = 1e-10
  )
})
