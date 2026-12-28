# Internal paired study (#399). Never replace methods or globals in the engine.
module HSquaredSpectralStudy
import Main.HSquared as HS
using LinearAlgebra: I
using SparseArrays: sparse

function candidate(y, X, ids, source, matrix, marker_names, ridge, se_method)
    guarded = HS._genomic_boundary_numerical_guard(nothing, "numerical_factorization_failure") do
        n = length(y)
        if source == "markers"
            names = isnothing(marker_names) ? nothing : String.(marker_names)
            construction = HS._genomic_activation_construction(matrix, ids;
                marker_names = names, ridge = ridge)
            Q, K, provenance = construction.Q, construction.K, construction.provenance
        else
            Q, K = matrix, nothing
            provenance = HS._genomic_precision_provenance(Q, ids)
        end
        # R checks the incidence matrix exactly before sending this compact design.
        spec = HS.animal_model_spec(y, X, sparse(1.0I, n, n), sparse(Q);
                                    ids = ids, method = :REML)
        check = HS._genomic_boundary_precheck(spec, provenance, K)
        check.ok || return (status = check.reason,)
        profile = HS._genomic_boundary_profile(spec, check)
        profile.status == "interior_profile" || return (status = profile.status,)

        # Calling the public solver here could silently time its dense fallback.
        fit = HS._fit_genomic_spectral_reml(spec)
        isnothing(fit) && return (status = "spectral_declined",)
        fit.converged || return (status = "nonconverged",)

        # Same acceptance limits as the AI interior check. The coarse spectral
        # search alone is insufficient evidence of a stationary global optimum.
        r, t = profile.profile_ratio, profile.exact.t_hat
        a, e = fit.variance_components.sigma_a2, fit.variance_components.sigma_e2
        ratio = a / (a + e)
        close(x, target) = abs(x - target) <= 1e-8 + 1e-5 * abs(target)
        HS._genomic_boundary_variances_representable(r*t, (1-r)*t) &&
            HS._genomic_boundary_variances_representable(a, e) &&
            close(a, r*t) && close(e, (1-r)*t) && close(ratio, r) ||
            return (status = "profile_mismatch",)
        for ll in (fit.likelihood.loglik, HS.sparse_reml_loglik(spec, a, e).loglik)
            abs(ll - profile.exact.loglik) / n <= 1e-8 || return (status = "objective_mismatch",)
        end
        HS._genomic_fd_log_gradient_norm(spec, a, e) <= 1e-8 ||
            return (status = "gradient_mismatch",)

        boundary = (status = "interior", reason = "spectral_interior",
                    profile_ratio = r, numerical_ratio = ratio,
                    boundary_epsilon = HS._GENOMIC_BOUNDARY_EPSILON,
                    profile_loglik = profile.exact.loglik,
                    lower_derivative_per_observation = profile.d0,
                    upper_derivative_per_observation = profile.d1)
        errors = HS._BridgeErrors()
        raw = HS._merge_inference(HS.result_payload(fit), fit, Symbol(se_method), errors)
        raw = HS._attach_plot_data(raw, fit, errors)
        isempty(errors.errors) || return (status = "postfit_error", errors = errors.errors)
        return (status = "interior", raw = raw, boundary = boundary, provenance = provenance)
    end
    return guarded.ok ? guarded.result : (status = "numerical_factorization_failure",)
end
end
