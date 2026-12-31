# Gaussian pedigree confidence sets and live bridge

Check additive variance, narrow-sense heritability and genetic correlation
for the supplied Gaussian model. Keep the existing interval methods intact.

With R 4.6.1 on Linux, `R CMD build .` followed by
`R CMD check --no-manual` on the tarball returned OK, including the
vignettes. The standard check recorded 5,046 passes, five warnings
and 255 skips. The separate live check used the matching HSquared.jl
implementation with Julia 1.13.5.

```sh
HSQUARED_REQUIRE_BRIDGE=true HSQUARED_JULIA_PROJECT="$path_to_HSquared" Rscript --vanilla tools/check_skips.R
bash tools/preamble_cap.sh
```

The live run recorded 7,330 expectations across 158 files, zero failures,
zero errors and eight allowed skips. The preamble check passed.
Coverage, width and availability remain open under #435.
