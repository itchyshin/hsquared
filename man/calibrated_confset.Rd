\name{calibrated_confset}
\alias{calibrated_confset}
\title{Experimental calibrated Gaussian pedigree heritability set}
\usage{
calibrated_confset(y, X, A, grid = seq(0, 1, length.out = 41),
  level = 0.95, nsim = 399L, seed = 1L, draws = NULL)
}
\arguments{
\item{y}{Numeric response vector in animal order.}
\item{X}{Full column rank fixed-effect design with positive residual degrees of freedom.}
\item{A}{Symmetric positive semidefinite additive relationship matrix in animal order. Supply the covariance matrix.}
\item{grid}{Strictly increasing numeric candidates in the range zero to one. The default includes both endpoints.}
\item{level}{Nominal confidence level between zero and one.}
\item{nsim}{Positive number of simulated responses per candidate.}
\item{seed}{Nonnegative integer seed for generated responses.}
\item{draws}{Optional list of animal-by-\code{nsim} response matrices in grid order. These replace generated responses.}
}
\description{
Fit a univariate Gaussian pedigree model with one record per animal by REML.
At each candidate, simulate from the fitted model with heritability fixed and
compare the constrained and unrestricted refits.
}
\details{
Heritability is the additive variance divided by the sum of the additive
and residual variances. The fitted covariance is the relationship matrix
scaled by the additive variance plus the identity scaled by residual
variance. The option is for small dense problems. A singular model at
heritability one leaves that candidate unresolved. A zero total or failure
to distinguish the relationship and residual components with the supplied
design leaves the estimate undefined.

The return describes tested grid points. Closer grid points and more draws
increase computation. Continuous interval coverage, repeated records,
permanent-environment effects, known sampling variance, non-Gaussian traits,
and genetic correlations require separate methods and validation.
}
\value{
A list containing the grid decisions, retained and unresolved runs,
point-fit status, and candidate tests with likelihood ratios and bootstrap
failure counts. The p-value bounds account for failed refits.
}
