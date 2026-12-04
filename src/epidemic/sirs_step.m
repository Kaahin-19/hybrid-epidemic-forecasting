function [next_state, stepper, step_incidence] = sirs_step(stepper, current_state, Rt_next)

%SIRS_STEP Advance one or multiple independent SIRS realisations by one day.
%
%   Syntax:
%       [next_state, stepper, step_incidence] = sirs_step(stepper, current_state, Rt_next)
%
%   Description:
%       Advances the prepared URDME SIRS model by one effective-Rt-driven
%       one-day interval. Each column of current_state is one epidemic
%       realisation with its own effective reproduction number, from which
%       the transmission rate is derived using the current susceptible state
%       and the recovery rate.
%
%       All realisations are advanced in a single URDME call, each as one
%       zero-diffusion voxel with the full population size as its volume, so
%       that they are mathematically uncoupled. Deterministic (uds)
%       integration uses ode23s with the default URDME tolerances. The
%       adaptive step size is shared by the realisations of one call, and the
%       block-diagonal sparsity pattern of the uncoupled system is supplied
%       for the numerical Jacobian of multiple realisations.
%
%       Stochastic solvers advance a single realisation per call, with the
%       random seed given by the stepper seed plus its call count. Multiple
%       realisations require the deterministic solver.
%
%       The step fails when any realisation is at or below the susceptible
%       threshold, has a non-positive or non-finite transmission rate, or
%       reaches a non-finite state. A deterministic integration that stops
%       before the end of the day is treated as a non-finite state, so that
%       an incomplete state is never returned.
%
%   Inputs:
%       stepper       - Reusable SIRS stepper returned by sirs_init.
%       current_state - 3-by-B matrix of current [S; I; R] states, with one
%                       column per realisation (3-by-1 for a single state).
%       Rt_next       - 1-by-B effective reproduction numbers driving the
%                       step (scalar for a single state).
%
%   Outputs:
%       next_state     - 3-by-B matrix of advanced [S; I; R] states.
%       stepper        - Updated stepper with the call count incremented by
%                        one per call.
%       step_incidence - 1-by-B entries into I during the step for a stepper
%                        built with track_incidence; empty otherwise.
%
%   See also PARTA_01_GENERATE_TRUTH, PARTA_03_RUN_FORECASTS,
%            PARTB_01_PREPARE_DATASETS, PARTC_03_RUN_FORECASTS,
%            FORECAST_CLOSED, SIRS_INIT.
%
% A. M. Kaahin 2026-06-01
% Modified: 2026-12-04

%% 1. Prepare Inputs
params           = stepper.model_params;
umod             = stepper.umod_template;
num_species      = size(umod.N, 1);
num_realisations = size(current_state, 2);
is_deterministic = strcmp(umod.solver, 'uds');

if num_realisations > 1 && ~is_deterministic
    error('EPIDEMIC:BatchRequiresDeterministicSolver', 'Multiple SIRS realisations require the deterministic uds solver, not %s.', umod.solver);
end

%% 2. Rt-to-Beta Domain Guard
S_current       = current_state(1, :);
below_threshold = S_current <= params.min_susceptible;

if any(below_threshold)
    error('EPIDEMIC:SusceptibleBelowThreshold', 'Susceptible state %.6g is at or below the configured minimum susceptible threshold %.6g.', S_current(find(below_threshold, 1)), params.min_susceptible);
end

beta_values = Rt_next .* params.gamma .* params.pop_size ./ S_current;

if any(~isfinite(beta_values) | beta_values <= 0)
    error('EPIDEMIC:InvalidBeta', 'Computed internal transmission rate must be finite and positive.');
end

%% 3. Configure URDME Step
umod.vol        = repmat(umod.vol, 1, num_realisations);
umod.sd         = ones(1, num_realisations);
umod.D          = sparse(num_species * num_realisations, num_species * num_realisations);
umod.ldata      = zeros(0, num_realisations);
umod.ldata_time = repmat(beta_values, 1, 1, numel(umod.tspan));

umod.u0         = zeros(num_species, num_realisations);
umod.u0(1:3, :) = current_state;

if is_deterministic
    umod.solverargs = {'odesolv', @local_ode23s};
end

if num_realisations > 1
    jacobian_pattern = kron(speye(num_realisations), ones(num_species));
    umod.solverargs  = [umod.solverargs, {'odeopts', odeset('RelTol', 1e-4, 'AbsTol', 1e-1, 'JPattern', jacobian_pattern)}];
end

umod.solve   = 1;
umod.parse   = 0;
umod.compile = 0;
umod.seed    = stepper.seed + stepper.call_count;
umod.U       = [];

%% 4. Advance State
umod = urdme(umod);

final_state    = reshape(umod.U(:, end), num_species, num_realisations);
next_state     = final_state(1:3, :);
step_incidence = final_state(4:end, :);

if any(~isfinite(next_state), 'all')
    error('EPIDEMIC:InvalidState', 'URDME produced a non-finite SIRS state.');
end

%% 5. Update Stepper
stepper.call_count = stepper.call_count + 1;
end

%% 6. Local Functions
function [t, y] = local_ode23s(odefun, tspan, y0, options, varargin)
%LOCAL_ODE23S Run ode23s and mark the final state as NaN when the integration stops early.
[t, y] = ode23s(odefun, tspan, y0, options, varargin{:});

if t(end) ~= tspan(end)
    y(end, :) = NaN;
end
end
