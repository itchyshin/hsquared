# Experimental calibrated genetic correlation

The private hsquared branch exposes `calibrated_correlation_set(Y, X, K, grid)`
as a separate experimental option. Use a complete paired Gaussian response
with one row per animal, a common full-rank design and the additive
genetic relationship covariance in the same record order. The Gaussian
REML covariance uses a two-by-two genetic trait covariance P and an
independent trait covariance Q. The univariate calibrated heritability
and additive variance entry point keeps its existing interface.

For each candidate the fit fixes the genetic correlation and refits
the two genetic scales and Q. The parameterization represents both
correlation endpoints exactly. If a qualifying genetic variance is zero,
the correlation is undefined and the corresponding simulations are skipped.
A comparison with a numerically unresolved weak variance stays unresolved.
If a candidate exposes a lower negative log likelihood than the fitted free
baseline, the observed set is withheld.

```r
result <- hsquared::calibrated_correlation_set(Y, X, K,
                                              grid = seq(-1, 1, .5), nsim = 39L)
result$tests
```

The per-candidate table includes the likelihood ratio, bootstrap p-value
bounds and counts for failed or skipped refits. More than 5% failed refits
produce an unresolved decision. The returned components approximate the
retained grid points.

The installed-package check replays the shared R and Julia response panels,
runs its own simulated draws and exercises missing responses, misaligned
record names and exact zero genetic variance. The independent dense
likelihood and exact endpoint checks use the private bivariate validation
lane. Coverage, repeated records and additional covariance components
require separate validation.
