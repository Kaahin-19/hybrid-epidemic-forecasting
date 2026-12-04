function [next_states, completed] = sirs_step_batch(stepper, current_states, Rt_next)

%SIRS_STEP_BATCH Advance independent deterministic SIRS states by one day in one solve.
%
%   Syntax:
%       [next_states, completed] = sirs_step_batch(stepper, current_states, Rt_next)
%
%   Description:
%       Advances B independent epidemic realisations with a single URDME call.
%       Each realisation is one voxel of the prepared SIRS model with zero
%       diffusion, its own effective-Rt-derived transmission rate, and the
%       full population size as its volume, so the realisations are
%       mathematically uncoupled. The solver is ode23s with the default URDME
%       tolerances; the block-diagonal sparsity pattern of the uncoupled
%       system is supplied for its finite-difference Jacobian. The adaptive
%       step size is shared, so results can differ from SIRS_STEP within the
%       solver accuracy.
%
%       The batch is reported as not completed when a realisation violates the
%       domain conditions of SIRS_STEP, when a state is not finite, or when
%       the integration stops before the end of the day. One realisation can
%       then have affected the others, and the returned states must not be
%       used.
%
%   Inputs:
%       stepper        - Reusable SIRS stepper returned by sirs_init with the
%                        deterministic uds solver.
%       current_states - 3×B matrix of current [S; I; R] states.
%       Rt_next        - 1×B effective reproduction numbers for the next step.
%
%   Outputs:
%       next_states - 3×B matrix of advanced [S; I; R] states; NaN when the
%                     batch is not completed.
%       completed   - Logical; true when every realisation was advanced by one
%                     full day.
%
%   See also SIRS_INIT, SIRS_STEP, FORECAST_CLOSED.
%
% A. M. Kaahin 2026-12-04

%% 1. Prepare Inputs
params      = stepper.model_params;
umod        = stepper.umod_template;
batch_size  = size(current_states, 2);
num_species = size(umod.N, 1);
next_states = nan(3, batch_size);
completed   = false;

if ~strcmp(umod.solver, 'uds')
    error('EPIDEMIC:BatchRequiresDeterministicSolver', 'Batched SIRS integration requires the deterministic uds solver, not %s.', umod.solver);
end

%% 2. Rt-to-Beta Domain Conditions
beta_values = Rt_next .* params.gamma .* params.pop_size ./ current_states(1, :);

if any(current_states(1, :) <= params.min_susceptible) || any(~isfinite(beta_values) | beta_values <= 0)
    return;
end

%% 3. Configure Independent Voxels
umod.vol        = repmat(umod.vol, 1, batch_size);
umod.sd         = ones(1, batch_size);
umod.D          = sparse(num_species * batch_size, num_species * batch_size);
umod.ldata      = zeros(0, batch_size);
umod.ldata_time = repmat(beta_values, 1, 1, numel(umod.tspan));

umod.u0         = zeros(num_species, batch_size);
umod.u0(1:3, :) = current_states;

jacobian_pattern = kron(speye(batch_size), ones(num_species));
umod.solverargs  = {'odesolv', @local_ode23s, 'odeopts', odeset('RelTol', 1e-4, 'AbsTol', 1e-1, 'JPattern', jacobian_pattern)};

umod.solve   = 1;
umod.parse   = 0;
umod.compile = 0;
umod.seed    = stepper.seed;
umod.U       = [];

%% 4. Advance States
umod = urdme(umod);

final_states = reshape(umod.U(:, end), num_species, batch_size);

if any(~isfinite(final_states), 'all')
    return;
end

next_states = final_states(1:3, :);
completed   = true;
end

%% 5. Local Functions
function [t, y] = local_ode23s(odefun, tspan, y0, options, varargin)
%LOCAL_ODE23S Run ode23s and mark the final state as NaN when the integration stops early.
[t, y] = ode23s(odefun, tspan, y0, options, varargin{:});

if t(end) ~= tspan(end)
    y(end, :) = NaN;
end
end
