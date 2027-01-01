# Four markers in 24 unrelated animals

PLINK 2 and `gwas(method = "single")` ranked the markers m2, m4, m1, m3.
Effects agreed to within 2.48e-6 and standard errors to within 3.14e-7.
Both programs fitted an intercept and one marker at a time. The runner supplies a post-fit object with unit
variances to the R bridge. It does not estimate pedigree variance components.

## Reproduce the comparison

Run these commands from the hsquared repository root. The first reads the
stored PLINK report with base R. The second needs the installed hsquared
package from this checkout, JuliaCall, a configured HSquared.jl project and
PLINK 2 on PATH (or the path to the executable in `PLINK2`).

```sh
Rscript inst/comparator-scripts/marker-scan.R
Rscript inst/comparator-scripts/marker-scan.R --live --plink2
```

Use either flag alone to run just that part. The runner calls PLINK with
[`--glm omit-ref allow-no-covars`](https://www.cog-genomics.org/plink/2.0/assoc).
It matches the existing `../genome_wide_scan_parity/` files by animal ID.
Each 0, 1 or 2 in `markers.csv` counts copies of C (ALT) with A as REF.
This matters for m1, where the C frequency is 0.625. Chromosome 1 and
positions 1 through 4 are placeholders for the VCF. The runner requires all
24 records from `phenotypes.csv` for every marker.

## Why the probabilities differ

The stored `scan.y.glm.linear` is the original PLINK report for the observed
trait. Its P column uses a two-sided t test with 22 residual degrees of
freedom. The bridge reports an approximate normal Wald probability.
For m2 these are 0.0000638253 and 0.000000863, respectively. The test checks
each formula separately. Both standard errors use the marker's residual
mean square. The serialized Julia fixture uses a supplied variance of one.

## Replay the permutations

Julia draws 300 index permutations with MersenneTwister seed 20264200.
R passes the same reordered responses to PLINK as 300 additional phenotypes.
Permuting the response is equivalent to permuting residuals here because the
null model has only an intercept. The runner computes the maximum across
markers for each permutation. PLINK fits the regressions. R calculates the permutation
probabilities.

For a marker with t statistic t and total centred sum of squares T, the
explained sum of squares is S = T t² / (22 + t²). At unit residual variance,
S is Julia's scan statistic. All 300 maxima agreed within the precision of
PLINK's printed statistics. For each marker the runner counts maxima at
least as large as its observed S, adds one and divides by 301. These
probabilities matched the bridge exactly. The smallest was 1/301 for m2.

For display, take the type-7 95th percentile of the maxima on the S scale
before converting it to LOD. The cutoffs were 1.752476 from R and Julia
and 1.752470 from PLINK. The add-one probability determines the decision.
The random stream can change between Julia versions. This comparison covers
one fixed panel. It says nothing about error rates across populations,
related animals, mixed-model scans or LOCO scans.

## Run details

On 2026-12-29 the comparison used PLINK v2.0.0-b.1.6 M1 (8 Dec 2026),
R 4.6.2, Julia 1.13.5 and HSquared.jl `19ffdc3` on Apple silicon.
The inputs came from hsquared `a7bfa73`. PLINK prints six significant
digits. The comparison allows 5e-6 relative error plus 1e-12 absolute
error per numeric field and 1.1e-5 relative error after squaring t.
The live R and Julia statistics use a tolerance of 1e-10.
