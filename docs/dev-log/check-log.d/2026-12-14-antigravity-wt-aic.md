# 2026-12-14 AIC multivariate response guard (Antigravity lane)

Goal: AIC.hsquared_fit() compared multivariate fits with payload$y, which is NULL for multivariate fits, so AIC(f1, f2) compared fits of different responses without error.

Branch: antigravity/aic-multivariate-response-1214 from origin/main. Found by a read-only Gemini audit of hsquared main; reproduced on unpatched main before the fix.

## Change

Added identical(fit$payload$Y, reference$payload$Y) to the matching-data guard; new test tests/testthat/test-aic-multivariate-response-guard.R.

## Results

New test: unpatched main 3 pass 1 fail; fixed 4 pass 0 fail (twice, identical). Full testthat on fixed tree: 5485 pass, 0 fail, 0 error, 143 skip; unpatched main: 5481 pass, 0 fail, 0 error, 143 skip.

Claim boundary: input-validation or numerical-stability bug fix only. No public API, estimand, convergence rule, default, or existing test expectation changed. No merge to main.
