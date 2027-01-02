# 58 — Gap-closure plan, 2027

> **Status: PROPOSED (2027-01-01).** Written by Claude (Fable 5.2) in Szymek's R
> lane at his request. Nothing here is authorized until the owners say so. This
> plan changes no capability status, no default and no public claim;
> `public_covered_count` stays **7** and the version stays **0.9.0**.

## 1. Purpose

Szymek's target for `hsquared` is a package that runs the common
quantitative-genetic analyses and largely replaces ASReml-R. In his words it
should fit exotic models such as factor-analytic ones, run GWAS-like genomic
analyses, handle ordinal and multinomial traits, estimate genetic correlations
and correlations between random effects (for example direct-maternal), and report
heritabilities and correlations on both the data and the link scale. He also
asked for a visualisation layer that shows multivariate covariance structures,
units connected across contexts, variance components from models with several
random terms, and GWAS results.

This document sets out the work between the package as it stands and that
target. It extends `41-lane-goal-to-1.0.md` and `36-phase3-6-execution-plan.md`;
it does not replace the release model in `ROADMAP.md`.

### Where the evidence comes from

Three read-only audits were run on 2027-01-01 by spawned subagents (Rose,
Florence, Shannon lenses), against hsquared `c40034dd` and HSquared.jl
`bfb23d5b7`. Their findings were spot-checked but not exhaustively re-verified.
Items marked *(inferred)* were read from code and not reproduced by running it.
**Each workstream therefore starts by confirming its own starting point.**

### Rules that apply to every item

- A capability moves to `covered` only through the Standard-Tier Covered-Flip
  Gate (`AGENTS.md`, `docs/dev-log/decisions.md` 2026-07-09): external
  comparator for component estimands, a pre-declared recovery study, a textbook
  anchor or an explicit no-anchor disclosure, Darwin and Boole sign-off, Rose
  audit. Building a feature and promoting it are separate steps.
- The Julia half of a paired change merges first.
- New grammar is frozen by Boole before it is implemented.
- Every new figure type is registered in `24-plotting-standard.md` first.
- Sizes: **S** is days, **M** is one to three weeks, **L** is one to three
  months of focused work including validation. They are rough.

## 2. Where the package stands

| Goal area | Works in R today | Main gap |
| --- | --- | --- |
| Core animal model | Covered: REML, h2, EBVs, fixed effects; common environment; independent extra random effects | REML only; intervals not calibrated; no fixed-effect SEs or Wald tests; `confint()`, `vcov()`, `anova()` stop |
| Repeatability | Fits, experimental | No comparator or recovery study |
| Factor-analytic and other structures | FA for one cell (4 traits, 1 factor, complete data); random regression covered for 2 coefficients | `fa()` grammar closed; low-rank not bridged; no heterogeneous, AR1 or spatial residuals in either language |
| Genetic correlations | Covered for 2 traits, unstructured | 3+ traits unvalidated; no r_g interval in R; recovery gate fails at r_g >= 0.9 |
| Correlated random effects | Direct-maternal r_am covered | No maternal permanent environment beside it; nothing general |
| Genomic and GWAS | GREML covered (opt-in); SNP-BLUP, single-step, metafounders experimental; `gwas()` mixed, single, LOCO | p-values nominal except the permutation option, which refuses related animals |
| Ordinal | Nothing in R | Julia `V6-ORDINAL` is covered but not bridged |
| Multinomial | Nothing | Absent from both languages |
| Other non-Gaussian | Binary/binomial logit and Poisson, experimental | Intercept only, one trait, animal effect only; probit, NB, Gamma exist in Julia only |
| Both scales | Three-field h2 on the non-Gaussian path, experimental | hsquared#201 open; no correlations or repeatability on the observation scale |
| Scale | Default animal model is sparse | Most other routes are dense, about 1,000 animals |
| Visualisation | Variance forest, EBV caterpillar, r_g heatmap, scree, three random-regression figures, Manhattan, QQ | No R or P matrix, no cross-context plot, no ratios panel, no GWAS map; several defects (section 4.2) |

Five of the seven covered capabilities need `engine_control = list(target = ...)`;
only the animal model and two-trait `cbind()` run on a plain `hsquared()` call.

## 3. Immediate work (days)

### 3.1 Land the spectral genomic route (hsquared#399)

State on 2027-01-01: prototype in draft PRs HSquared.jl#548
(`claude/spectral-genomic-boundary-399`) and hsquared#439
(`claude/spectral-genomic-bridge-399`). Both full suites pass on the branches.
Not merged.

- The boundary wrapper already computes an eigen-decomposition profile as a
  cross-check beside dense AI-REML. The prototype's opt-in `solver = :spectral`
  accepts that profile optimum when it passes the checks the wrapper already
  applies in its `interior_rescued` branch, and otherwise falls through to the
  current path. No new numerical code.
- Measured on the seed-1 panel (2,000 animals, 10,000 markers): whole R call
  12.75 s to 7.45 s; variances agree to 5e-8, log-likelihood to 3e-12, h2 SE to
  4e-10 (AI) and 4e-8 (observed); boundary cases identical.

**Overlap found the same day.** Two Codex drafts from 2026-12-28 already address
this issue and were not linked from it: HSquared.jl#531 adds a standalone
`fit_genomic_spectral_reml(y, X, Z, G)` (233 source lines), and hsquared#421 adds
`R/genomic-spectral.R` with its own Julia helper (whole call 19.73 s to 13.40 s on
their host). The Claude prototype was written without knowledge of them. The two
designs differ: the drafts add a second solver beside the boundary wrapper; the
prototype adds about 30 lines inside the wrapper and reuses its existing profile
and acceptance checks, so the boundary record R reads is unchanged. Step 0 below
is to choose one, not to merge both.

Steps:

0. Gauss and Hopper compare the two designs on the same host and data, and the
   owners pick one. Candidate merge: keep the wrapper-level switch for the R
   route and take the drafts' independent dense reference tests as extra parity
   evidence. **S**
1. Done 2027-01-01: full Julia and live R suites pass; paired drafts open.
2. Gauss and Hopper review. Decide whether the finite-difference gradient check
   (five dense likelihood evaluations) can be replaced by the analytic profile
   derivative already in `_genomic_profile_derivative`. That would remove most of
   the remaining fit time, but the check is part of the frozen doc-46 contract,
   so it needs Fisher and Noether and a recorded decision. **S**
3. Boole names the public control (for example
   `engine_control = list(genomic_solver = "spectral")`) to replace the prototype
   `options(hsquared.genomic_solver = )`. **S**
4. Owner decision on making spectral the default for eligible fits. Until then it
   stays opt-in.
5. The rest of the call is now the larger part: `result_payload` 1.2 s,
   construction 1.25 s, about 2 s of interval, plot data and marshalling. Profile
   those next. **S**
6. Part 2 of the issue: great-tit animal-plus-permanent-environment timing, on
   saved data. **S**

### 3.2 Stale documentation

Each is a small docs-only fix; do them as one Rose-audited slice. **S**

- `06-public-claims-register.md`: the `validation_status()` covered count reads 4,
  the code has 6; the Julia ladder count is out of date.
- `capability-status.md` and the register say genomic h2 SEs and intervals error;
  the code returns them (hsquared#294).
- `current-limits.Rmd` and `?hs_control` describe the default route's dense-cell
  cap differently.
- Help for `covariance_standard_errors()` and `covariance_structure_lrt()` calls
  the multivariate engine row partial; it is covered.
- `ROADMAP.md` lists ordinal and Gamma as planned without saying the engine has
  them.
- Plot text: "no R threshold activation", "supplied-K_g descriptive", and the
  opt-in multivariate instructions in `R/autoplot.R` and the visualisation
  article.
- The ledger's plot row omits two random-regression figures.

### 3.3 Figure defects

Confirm each by rendering, then fix with a regression test. **S** each.

1. Multivariate variance forest overplots all traits on two rows *(inferred)*.
2. Direct-maternal covariance is drawn as a variance *(inferred)*.
3. The h2 whisker is a logit-delta interval on the engine path but labelled
   "+/- 1.96 SE".
4. No figure marks a boundary or non-converged fit.
5. Long caveat subtitles are not wrapped *(inferred)*.
6. The EBV caterpillar joins unrelated animals with a ribbon.

### 3.4 Backlog of issues and pull requests

See section 7.

### 3.5 Working environment

- Szymek's checkouts are in OneDrive, which flattens symlinks and leaves conflict
  copies inside `.git`. Recommended: clone both repos outside OneDrive.
- CI provisions no Julia, so covered evidence rests on local runs. Consider one
  scheduled live job (Grace); `test-coverage-julia` already exists on PRs.
- `air` and `graft` are not installed on Szymek's machine.

## 4. Workstreams

Ordered by leverage, not by size. Lanes: **R**, **J** (Julia), **both**.

### 4.1 Bridge what the engine already has (R, M)

The cheapest large gain: several goals are met in Julia and invisible from R.

| Item | Engine status | R work | Gate before any claim |
| --- | --- | --- | --- |
| Ordinal probit (`V6-ORDINAL`) | covered, scoped (A = I, repeated records) | Family object, payload, normalizer, extractors, per-category observation-scale output | Fixture parity with the engine; engine scope must first widen to a pedigree A (J, M) |
| Probit binary (`V6-PROBIT`) | partial | `binomial(link = "probit")` on the non-Gaussian path | Parity |
| Gamma | covered | Family and bridge | Parity |
| Negative binomial, beta-binomial | partial | Family and bridge | Parity |
| `nested_lrt` | exists | `anova()` for nested fits with the boundary mixture | Test against hand-computed statistics |
| `genetic_correlation_interval` | exists (Fisher z) | Wire into `genetic_correlation()` and `confint()` | Parity |
| Low-rank G | experimental | Bridge behind `engine_control` | Parity; stays experimental |
| APY | partial | Bridge | Parity |
| Eigenvectors and scaled loadings | computed, dropped by the R normalizer | Keep them in the result | Parity |
| Sire model | partial | Grammar plus bridge | Boole ruling first |

Order: ordinal, then `anova()` and the r_g interval, then the other families.

### 4.2 Visualisation (R first, J mirror; M overall)

Design rule: an exported `autoplot_data(object, type, ...)` returns a tidy data
frame plus metadata, and the plot method only draws. Test the data layer; add
image snapshots. Add a colour-blind-safe categorical palette (Okabe-Ito) before
any multi-series figure.

| # | Figure | Serves | Data today | Size |
| --- | --- | --- | --- | --- |
| V1 | `autoplot_data()` plus one guard layer that marks boundary and non-converged fits | All | Yes | S-M |
| V2 | `autoplot(fit, "variance", scale = "proportion")`, trait-aware | Multi-term, repeatability, multivariate, direct-maternal | Yes | S |
| V3 | `autoplot(fit, "ratios")`: h2, repeatability, c2, m2, total h2 side by side, each with its stored interval and method named | Same | Yes | S |
| V4 | `autoplot(fit, "covariance", which = "G"/"R"/"P", scale = "correlation"/"covariance")`, estimate and SE in each cell | Multivariate | G, R and SEs yes; P is derived | M |
| V5 | `autoplot(fit, "correlations")`: pairwise r_g, r_e, r_am forest with Fisher-z bounds | Multivariate, direct-maternal | Yes, with 4.1 | S |
| V6 | `autoplot(fit, "cross_context", traits, ids, n_max)`: one line per animal across traits, with the model r_g printed on the figure | Multivariate with sex or environment as traits; direct against maternal | Lines yes; per-line bands need multivariate PEV (J, M) | M |
| V7 | `autoplot(fit, "rr_individual")`: individual random-regression curves | Random regression | Yes | S-M |
| V8 | `autoplot(scan, "manhattan", map = , p = "nominal"/"genome_wide")` | `gwas()` | Yes, user supplies a marker map | S-M |
| V9 | `autoplot(scan, "qq", envelope = TRUE)` | `gwas()` | Yes | S |
| V10 | `autoplot(scan, "effects", top = )` | `gwas()` | Yes | S |
| V11 | `autoplot(scan, "region", lead, markers, map, window)` with LD | `gwas()` | Yes, user passes markers | M |
| V12 | FA loadings plot and a G biplot with eigenvalue intervals | Multivariate, FA | Needs 4.1 eigenvectors and a sampling routine (J) | L |

Notes:

- V6 must say on the figure that the correlation among plotted breeding values is
  not the genetic correlation, because shrinkage pulls predictions together.
- V8 draws a threshold line only for the permutation p-value; nominal p-values
  keep a "visual only" Bonferroni line.
- V12 conflicts with plotting-standard section 2 ("axis directions never drawn").
  It needs a Kirkpatrick and Noether ruling before design.
- Rebuild `visualizing-models.Rmd` on real fitted objects, so its labels match
  live fits.

Build order: section 3.3 defects, V1, V2 and V3, V4 and V5, V6, V8 to V10, then
V7, V11, V12.

### 4.3 Inference toolkit (mostly R, M)

1. Fixed-effect SEs and Wald tests: `vcov()`, `summary()` coefficient table.
   The coefficient covariance comes from the mixed-model equations inverse the
   engine already factorises; confirm what the payload carries. **S-M, both**
2. `anova()` for nested models (from 4.1). **S**
3. `confint()` for variance components, ratios and correlations, naming the
   method of each interval. **M**
4. Fix or bound a variance parameter, and starting values on every route
   (the sparse repeatability route ignores `initial`). **M, both**
5. `predict(newdata = )`: fixed-effect predictions, predictions for new levels,
   and classify-style predicted means. **M, R**
6. ML as well as REML, where the engine supports it. **S-M**
7. Interval calibration. This is the 1.0 blocker in the release model: coverage
   studies per model under doc 34, and the calibrated-likelihood work in
   hsquared#435/#436 and the four-interval comparison in #410. **L, both**

### 4.4 Covariance grammar and correlated random effects (both, L)

1. Boole freezes one grammar for covariance structures on any term: `us()`,
   `diag()`, `fa(k)`, `lowrank(k)`, and random slopes `(x | g)`.
2. Multivariate beyond two traits: validate t = 3 and 4 unstructured; fix or
   document the recovery failure at r_g >= 0.9; per-trait PEV and `predict()` for
   multivariate fits.
3. Factor-analytic: open `fa()` beyond the 4-trait 1-factor cell, with SEs,
   rotation convention, rank selection, and an external comparator. ASReml is
   unavailable, so the candidates are sommer and a recovery study.
4. Direct-maternal: add maternal permanent environment beside the 2x2 G;
   validate the independent maternal model; a second comparator for r_am.
5. General correlated random effects between any two terms sharing levels.
6. Multivariate repeated records (hsquared#237 route): recovery and comparator.
7. Random regression: order above 2, permanent-environment term, heterogeneous
   residual, combination with other effects (`32-random-regression-r-roadmap.md`).

### 4.5 Non-Gaussian breadth (both, L)

1. Fixed predictors on the non-Gaussian path. Today it is intercept-only, which
   rules out most real analyses; do this first. **M**
2. More than one random effect on that path (permanent environment, maternal). **M**
3. Ordinal with a pedigree relationship, bridged to R (with 4.1). **M**
4. Multinomial: new in both languages. Needs a design document first: nominal
   against ordered categories, reference-category or liability parameterisation,
   the estimand for heritability of a category, and a comparator (MCMCglmm
   `categorical`, brms). **L**
5. Multivariate non-Gaussian and mixed-family models; the GLLVM route is the
   natural home. **L**

### 4.6 Reporting on both scales (both, M)

1. Close hsquared#201: the three-field contract (latent, liability, observation),
   accessor names, the binomial naming migration, and the `NaN` with varying
   trials.
2. Observation-scale repeatability and other ratios.
3. Genetic correlations on both scales, once 4.5 item 5 exists.
4. A comparator table against QGglmm for every family and link.
5. Resolve the possible mismatch between the engine's Poisson latent-h2 text and
   the R contract *(inferred)*.

### 4.7 Genomic and GWAS (both, M-L)

1. Spectral route (section 3.1) and default activation of `genomic()` (doc 44 G5
   hold).
2. Single-step and metafounder comparators (AGHmatrix, BLUPF90); Gamma
   estimation (doc 30).
3. GWAS calibration for related animals and repeated records. The permutation
   option refuses them today. Options: a relatedness-aware permutation or a
   parametric bootstrap under the fitted model.
4. One open owner decision from `after-task/2026-12-23-gwas-nominal-columns.md`:
   whether `genome_wide = TRUE` accepts a fit that stopped as
   `unidentified_ridge`. No reported number depends on the variance split any
   more, so the case for accepting it is stronger. (The nominal-columns defect
   listed beside it in the first December report was fixed the same day.)
5. Marker map on the `gwas()` result (chromosome, position), for V8 and V11.
6. LOCO: estimate variance components on the genomic scale it uses.
7. QTL and eQTL scans stay planned.

### 4.8 Residual structures (both, L)

Nothing exists in either language. Order: heterogeneous residual variance by
group, then the random-regression residual, then AR1 for repeated measures, then
separable AR1 x AR1 spatial. Each needs grammar, an estimator, and a comparator
(nlme, glmmTMB, sommer).

### 4.9 Scale (J-led, L)

1. Inventory every route's memory and time against n, and publish the measured
   ceilings.
2. Move the dense routes to the sparse or matrix-free machinery that already
   exists for the default and repeatability routes, in order of use: two-effect
   and multi-effect, multivariate, direct-maternal, random regression.
3. Fix the default route's `boundary_score_unresolved` failure near V_A = 0 above
   512 animals.
4. Make log-likelihoods comparable between dense and sparse routes
   (HSquared.jl#365).
5. Accelerator and threaded backends stay in Phase 8.

### 4.10 Remaining ASReml features (both, L, later)

Dominance and epistasis (the engine exports `dominance_relationship`), inbreeding
as a covariate, genetic groups and unknown-parent groups, and the Phase 7
inheritance systems. Sequence after 4.1 to 4.6.

## 5. Suggested sequence

| Wave | Contents | Why here |
| --- | --- | --- |
| 0 (now) | Sections 3.1 to 3.5; backlog triage (section 7) | Clears the deck; all small |
| 1 | 4.1 bridge items; 4.2 V1 to V5; 4.3 items 1 to 3 | Highest return per week; mostly R; no new statistics |
| 2 | 4.5 item 1; 4.6 items 1 and 2; 4.2 V6, V8 to V10; 4.7 items 3 to 5 | Makes non-Gaussian and GWAS usable on real data |
| 3 | 4.4 items 1 to 4; 4.9 items 1 to 3; 4.3 items 4 to 6 | The grammar freeze unlocks the multivariate and FA work |
| 4 | 4.5 items 3 to 5 including multinomial; 4.8; 4.4 items 5 to 7 | New engine work, longest validation |
| Throughout | 4.3 item 7 (interval calibration) | The 1.0 gate; runs per model as each stabilises |

Waves 1 and 2 can run as parallel R and Julia lanes. Each item still closes with
the Definition of Done in `AGENTS.md`.

## 6. Decisions needed from the owners

1. Is this the priority order? In particular: bridging before new engine work,
   and multinomial in wave 4.
2. Spectral genomic solver: opt-in only, or default for eligible fits after
   review (section 3.1)?
3. May the analytic profile derivative replace the finite-difference check in the
   frozen doc-46 boundary contract?
4. The `gwas(genome_wide = TRUE)` decision on `unidentified_ridge` fits (section 4.7
   item 4).
5. Which comparator stands in for ASReml on factor-analytic and residual-structure
   models, given ASReml is unavailable and forbidden as a covered leg.
6. Whether G biplots are allowed (plotting-standard section 2).
7. Multinomial scope: nominal, ordered, or both, and which estimand.
8. Whether CI should run one live Julia job on a schedule.

## 7. Backlog of issues and pull requests

Read-only triage on 2027-01-01 (Shannon subagent) at hsquared `c40034dd` and
HSquared.jl `bfb23d5b7`. Nothing was closed, merged or commented on. Verdicts are
recommendations; every close or merge is the owners' call. No draft has run
under the CI tiers introduced in #437/#438, and none was run locally.

### 7.1 hsquared pull requests (22 open)

| PR | What | Verdict | Next action |
| --- | --- | --- | --- |
| #436 | `calibrated_confset()`, `calibrated_correlation_set()` | Needs a rebase, then owner decision | Conflicts with `main` (coordination board); owner accepts two experimental exports; merge after HSquared.jl#545 |
| #415 | Four-method h2 intervals | Superseded | Its three files are inside #436; close when #436 merges |
| #412 | GREML vignette example | Superseded | #363 was fixed on `main` through #396; keep the test only if wanted |
| #416 | Random-regression scale rewrite | Owner decision | #299 is already closed by #393; decide with HSquared.jl#525, or close both |
| #413 | lme4-style S3 extractors | Owner decision | New exports, no NEWS entry; Boole and Emmy review; pairs HSquared.jl#527 |
| #414 | `hsquared(method = )` alias, richer summary | Owner decision | New public argument; twin HSquared.jl#528 has failing CI |
| #421 | Genomic spectral comparator | Hold | Overlaps section 3.1 |
| #427 | Getting-started vignette | Needs work | Confirm the pre-computed output reproduces; Pat and Rose pass; leaves #426 open |
| #424 | BLUPF90 parity | Needs work | Windows `R CMD check` failed; cause not found |
| #431 | MCMCglmm parity | Owner decision | Edits evidence text in `validation-status.R` and the ledgers; no status flip |
| #417 to #420 | Parity tests plus `R/` changes | Mergeable after a lens review | Behaviour changes; then live suite |
| #422, #423, #425, #429, #430, #432, #433, #434 | Parity tests and comparator scripts | Mergeable | One at a time, live suite each; #429 adds `nlme` to Suggests |

No two parity drafts touch the same file, and none overlaps the merged #428.
Together they add about 6,500 lines of tests that have not met the skip-list gate.

### 7.2 hsquared issues (15 open)

| Issue | Verdict | Next action |
| --- | --- | --- |
| #435, #410 | Keep | Close with #436 if its coverage checks are met |
| #426 | Keep | #427 covers the R half; the Julia quickstart half has no PR |
| #399 | In progress | Section 3.1 |
| #201 | Needs follow-up | No `liability_heritability()` on `main`; section 4.6 |
| #123 | Keep, relabel | Not a duplicate: it is the R wrapper of HSquared.jl#263; drop `duplicate-candidate` |
| #23 | Update body, then close | `gwas()` exists; body cites a twin issue that is closed; split the marker-map remainder (section 4.7 item 5) |
| #22 | Update body | `blocked` label is stale; a bounded FA route exists; section 4.4 |
| #10 | Update body, close candidate | Two-trait row is covered; multivariate repeated records still partial |
| #24 | Keep, relabel | The October "park" decision was never labelled |
| #25, #9 | Keep | Planned and roadmap |
| #5, #6, #7 | Keep, update body | June text and status lines |

### 7.3 HSquared.jl pull requests (20 open)

| PR | What | Verdict | Next action |
| --- | --- | --- | --- |
| #545 | Calibrated confidence sets | Mergeable, pending owner OK on exports | Merge before hsquared#436 |
| #529 | Pedigree h2 profile and bootstrap | Superseded | All five files are inside #545 |
| #536, #538, #540, #541 | Matrix-free REML, payload v2, factor coding, metafounder MME | Mergeable | All edit the changelog, so merge `main` in between; #536 changes seeded likelihood values |
| #537 | `meta_V` / `fit_meta` | Needs a rebase, then owner decision | New capability |
| #539 | SNP-BLUP ordering | Needs a rebase | |
| #532 | Covariance LRT | Mergeable after undraft and CI | Feeds section 4.1 |
| #524 | Multi-effect boundary exit | Mergeable after Gauss review | First of a stack |
| #533 | Flat-ridge flag | Needs work | Same function as #524; new result fields need Hopper |
| #534 | Boundary SE, one-sided profile interval | Needs work | Retarget to `main` after #524 and #533; CI not run |
| #525 | Random-regression standardisation | Owner decision | With hsquared#416 |
| #526, #530 | Post-fit AI cache; selected-inverse speed-up | Mergeable after Karpinski review | Section 4.9 |
| #527, #528 | StatsAPI extractors; `StatsAPI.fit` and `method =` alias | Owner decision | #528 fails on Julia 1.10 |
| #531 | Spectral genomic REML | Hold | Overlaps section 3.1 |
| #544 | 0.10.0 release preparation | Owner decision | Version choice; merge last |
| #498 | Arc 1 handover (543 files) | Owner decision | Engine part merged as #519; conflicting and 243 commits behind |

### 7.4 HSquared.jl issues (32 open)

- **Closable now, owner confirms:** #364, #360, #387 (duplicate candidate), and
  #372 if all six of its decisions are recorded (two were confirmed).
- **Close when the pull request merges:** #523 and #543 with #545; #426 with #524
  and #534; #416 with #533; #408 with #526; #375 with #530 (partly); #263 with #537.
- **Keep:** #542, #474, #475, #415, #376, #359, #358, #53, #51.
- **Keep, update body (June ledgers):** #61, #58, #56, #49, #44, #42, #41, #37,
  #8, #7, #6, #5.

### 7.5 Order for clearing the backlog

1. Settle section 3.1 step 0, so the spectral work is one pair of PRs. Hold
   hsquared#421 and HSquared.jl#531 until then.
2. Calibrated pair: HSquared.jl#545, then hsquared#436 rebased. Close
   HSquared.jl#529 and hsquared#415, then the four issues they resolve.
3. Close hsquared#412.
4. Julia mergeable waves one at a time: #541, #540, #538, #536; rebase #539;
   undraft #532.
5. Julia likelihood stack: #524, #533, then #534 retargeted.
6. Julia performance: #526, #530.
7. R test-only waves one at a time, then #417 to #420 after review; fix #424.
8. Owner decisions: the API pairs, the random-regression pair, #431, `meta_V`,
   #427, HSquared.jl#498, and the 0.10.0 version last.
9. Issue hygiene: update and relabel hsquared #23, #22, #10, #24, #123.

Merging in bulk is the risk: eight Julia PRs edit the changelog and three edit
`src/likelihood.jl`, which the spectral prototype also edits.

### 7.6 Not determined

- Why hsquared#424 fails on Windows and HSquared.jl#528 on Julia 1.10.
- Whether the R parity tests need unmerged Julia behaviour at run time.
- Whether #436 and #545 meet the coverage checks that #435 and #543 ask for.
- Which remote branches are abandoned: 26 in hsquared and 102 in HSquared.jl are
  not contained in `main`, but squash merges inflate both counts.
- The Julia coordination board has no rows for the December PRs.
