"""
Placing guns: choose where a row of observers stands so their union sees as much
of the field as possible.

The objective is `coverage_score`, the fraction of the sampled grid the guns'
viewsheds cover together. Two recipes from Jason Brownlee's *Clever Algorithms*
(Ch.6, Swarm) search the box of z positions: particle swarm and firefly.
"""

using Random

"""
    particle_swarm(objective, lower, upper; particles=30, iterations=120, seed=1)

Maximise `objective` (a `Vector{Float64} -> Float64`) inside the box
`[lower, upper]` with the book's particle swarm: inertia weight 0.7, cognitive
and social pulls 1.49, and velocities clamped to each dimension's width.
Returns `(best, score, history)`, where `history` is the best score after each
iteration.
"""
function particle_swarm(objective, lower::AbstractVector{<:Real}, upper::AbstractVector{<:Real};
                        particles::Int = 30, iterations::Int = 120, seed::Int = 1)
    n = length(lower)
    lo = Float64.(lower)
    hi = Float64.(upper)
    span = hi .- lo
    rng = MersenneTwister(seed)

    position = [lo .+ rand(rng, n) .* span for _ in 1:particles]
    velocity = [(rand(rng, n) .- 0.5) .* span for _ in 1:particles]
    scores = [objective(p) for p in position]
    best = copy.(position)
    best_score = copy(scores)
    leader = argmax(scores)
    global_best = copy(position[leader])
    global_score = scores[leader]

    # Book parameters.
    inertia = 0.7
    cognitive = 1.49
    social = 1.49

    history = Float64[]
    for _ in 1:iterations
        for i in 1:particles
            r1 = rand(rng, n)
            r2 = rand(rng, n)
            velocity[i] .= inertia .* velocity[i] .+
                           cognitive .* r1 .* (best[i] .- position[i]) .+
                           social .* r2 .* (global_best .- position[i])
            velocity[i] .= clamp.(velocity[i], -span, span)
            position[i] .= clamp.(position[i] .+ velocity[i], lo, hi)

            scores[i] = objective(position[i])
            if scores[i] > best_score[i]
                best[i] .= position[i]
                best_score[i] = scores[i]
            end
            if scores[i] > global_score
                global_best .= position[i]
                global_score = scores[i]
            end
        end
        push!(history, global_score)
    end

    return (best = global_best, score = Float64(global_score), history = history)
end

"""
    firefly_algorithm(objective, lower, upper; fireflies=30, iterations=120, seed=1)

Maximise `objective` inside the box `[lower, upper]` with the book's firefly
algorithm: a firefly moves towards every brighter one, scaled by
`beta0 * exp(-gamma * r^2)`, plus a random jitter of `alpha`. Returns
`(best, score, history)` like `particle_swarm`.
"""
function firefly_algorithm(objective, lower::AbstractVector{<:Real}, upper::AbstractVector{<:Real};
                           fireflies::Int = 30, iterations::Int = 120, seed::Int = 1)
    n = length(lower)
    lo = Float64.(lower)
    hi = Float64.(upper)
    span = hi .- lo
    rng = MersenneTwister(seed)

    position = [lo .+ rand(rng, n) .* span for _ in 1:fireflies]
    scores = [objective(p) for p in position]

    # Book parameters: step size, attractiveness at zero distance, absorption.
    alpha = 0.2
    beta0 = 1.0
    gamma = 1.0

    history = Float64[]
    for _ in 1:iterations
        # Intensities from the start of the generation drive the moves; each
        # firefly is evaluated once afterwards, so a generation costs `fireflies`
        # objective calls rather than one per pair.
        intensity = copy(scores)
        for i in 1:fireflies
            for j in 1:fireflies
                (i == j || intensity[j] <= intensity[i]) && continue
                distance = sqrt(sum(abs2, position[j] .- position[i]))
                beta = beta0 * exp(-gamma * distance^2)
                jitter = alpha .* (rand(rng, n) .- 0.5)
                position[i] .= clamp.(position[i] .+
                                      beta .* (position[j] .- position[i]) .+ jitter, lo, hi)
            end
        end
        scores = [objective(p) for p in position]
        push!(history, maximum(scores))
    end

    winner = argmax(scores)
    return (best = copy(position[winner]), score = Float64(scores[winner]), history = history)
end

"""One gun per z, all at the same `x` and eye `height` above the ground."""
gun_observers(zs; x, height) = [Observer(x, z, height) for z in zs]

"""
    coverage_score(field, zs; x, height, samples=64) -> Float64

Fraction of the sampled field seen by guns at `x` and every z in `zs`. The
viewsheds are unioned first; `samples` is the viewshed grid's side, which trades
accuracy for speed.
"""
function coverage_score(field::Field, zs; x, height, samples::Int = 64)
    seen = coverage(viewsheds(field, gun_observers(zs; x, height); max_samples = samples))
    return seen === nothing ? 0.0 : visible_fraction(seen)
end

"""
    optimize_guns(field; algorithm=:pso, guns=12, x, z_start, z_end, height,
                  samples=64, seed=1)

Search for `guns` z positions in `[z_start, z_end]` that maximise
`coverage_score`. Returns `(best, score, history, zs)`, with `zs` the winning
positions; `algorithm` is `:pso` or `:firefly`.
"""
function optimize_guns(field::Field; algorithm::Symbol = :pso, guns::Int = 12,
                       x, z_start, z_end, height, samples::Int = 64, seed::Int = 1)
    lower = fill(Float64(z_start), guns)
    upper = fill(Float64(z_end), guns)
    objective(zs) = coverage_score(field, zs; x = x, height = height, samples = samples)
    result = if algorithm === :pso
        particle_swarm(objective, lower, upper; seed = seed)
    elseif algorithm === :firefly
        firefly_algorithm(objective, lower, upper; seed = seed)
    else
        error("unknown algorithm: $algorithm (use :pso or :firefly)")
    end
    return (best = result.best, score = result.score, history = result.history,
            zs = result.best)
end
