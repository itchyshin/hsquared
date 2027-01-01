test_that("the GREML example passes an identifiable marker kernel to the bridge", {
  article <- testthat::test_path(
    "..", "..", "vignettes", "articles", "fitting-models.Rmd"
  )
  skip_if_not(file.exists(article), "pkgdown article excluded from builds")
  lines <- readLines(article, warn = FALSE)
  start <- which(lines == "```{r genomic-greml}")
  expect_length(start, 1L)
  end <- min(which(lines == "```" & seq_along(lines) > start))
  code <- lines[(start + 1L):(end - 1L)]
  expect_no_match(
    paste(code, collapse = "\n"),
    "Ginv\\s*(<-|=)\\s*diag\\s*\\("
  )

  # Run the article's setup and validate its actual formula without Julia.
  withr::local_preserve_seed()
  env <- new.env(parent = environment())
  fit <- grep("^fit_g <-", code)
  expect_length(fit, 1L)
  eval(parse(text = code[seq_len(fit - 1L)]), env)
  assignment <- parse(text = code[fit:length(code)])[[1L]]
  call <- assignment[[3L]]
  expect_identical(eval(call$control, env)$engine_control$target, "genomic")
  call$control <- quote(hs_control(engine = "validate"))
  spec <- suppressMessages(eval(call, env))
  payload <- hsquared:::hs_build_bridge_payload(spec)

  ids <- env$g_dat$id
  expect_identical(anyDuplicated(ids), 0L)
  expect_identical(dimnames(env$Ginv), list(ids, ids))
  expect_true(isSymmetric(env$G))
  expect_gt(min(eigen(env$G, symmetric = TRUE, only.values = TRUE)$values), 0)
  expect_gt(stats::sd(env$G[lower.tri(env$G)]), 0)
  expect_identical(payload$relationship_source, "supplied_Ginv")
  expect_identical(payload$ids, ids)
  expect_equal(payload$Ginv, unname(env$Ginv))
  expect_equal(payload$Ginv %*% unname(env$G), diag(length(ids)))

  # REML removes the fixed effects. On the remaining contrasts, the genomic
  # and residual covariance matrices must be linearly independent (#363).
  Z <- as.matrix(payload$Z)
  Vg <- Z %*% solve(payload$Ginv) %*% t(Z)
  X <- payload$X
  I <- diag(nrow(X))
  P <- I - X %*% solve(crossprod(X), t(X))
  variance_rank <- function(V) {
    qr(cbind(as.vector(P %*% V %*% P), as.vector(P)))$rank
  }
  expect_equal(variance_rank(Vg), 2L)
  expect_equal(variance_rank(I), 1L)
  expect_equal(variance_rank(0.75 * I + 0.25), 1L)
})

# Also exercise the supplied-inverse path when the article is absent.
test_that("the genomic payload links marker relationships to phenotype IDs", {
  M <- rbind(a = c(0, 1, 0), b = c(0, 1, 1), c = c(2, 0, 2), d = c(2, 2, 1))
  p <- colMeans(M) / 2
  W <- sweep(M, 2, 2 * p)
  G <- tcrossprod(W) / (2 * sum(p * (1 - p))) + diag(0.01, nrow(M))
  Ginv <- solve(G)
  dat <- data.frame(id = c("d", "a", "c", "b"), y = c(2, 1, 3, 1.5))
  spec <- hsquared:::hs_build_model_spec(
    y ~ genomic(1 | id, Ginv = Ginv),
    data = dat,
    family = stats::gaussian(),
    REML = TRUE
  )
  payload <- hsquared:::hs_build_bridge_payload(spec)
  expect_identical(payload$ids, rownames(M))
  expect_equal(payload$Ginv, unname(Ginv))
  Z <- as.matrix(payload$Z)
  expect_equal(
    unname(Z %*% solve(payload$Ginv) %*% t(Z)),
    unname(G[dat$id, dat$id])
  )
})
