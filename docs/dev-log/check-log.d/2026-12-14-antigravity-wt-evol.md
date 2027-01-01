# 2026-12-14 evolvability direction scaling (Antigravity lane)

Goal: hs_normalize_direction() squared direction entries directly: c(1e200, 1e200) overflowed and evolvability/respondability/conditional_evolvability/autonomy silently returned 0 or Inf; c(1e-200, 1e-200) underflowed and was rejected as zero.

Branch: antigravity/evolvability-direction-scale-1214 from origin/main. Found by a read-only Gemini audit of hsquared main; reproduced on unpatched main before the fix.

## Change

Scale the direction by its largest absolute entry before squaring, matching HSquared.jl _normalize_beta; new test tests/testthat/test-evolvability-direction-scale.R.

## Results

New test: unpatched main 0 pass, 1 fail, 1 error; fixed 13 pass 0 fail (twice, identical). Full testthat on fixed tree: 5494 pass, 0 fail, 0 error, 143 skip; unpatched main: 5481 pass, 0 fail, 0 error, 143 skip. Existing test-evolvability*.R pass.

Claim boundary: input-validation or numerical-stability bug fix only. No public API, estimand, convergence rule, default, or existing test expectation changed. No merge to main.
