# Scrap Rivals Arena

A standalone Luau example for deterministic multiplayer arena rounds, combat and scoring, extracted from the Scrap Rivals Roblox prototype. It shows tied rankings, knockout attribution, round boundaries, and disconnect/forfeit handling. This is an offline simulation example, not a complete Roblox experience.

## Quick start

Install the [official Luau CLI](https://github.com/luau-lang/luau/releases), put its executable on PATH and run from the repository root:

    luau examples/score_heat.luau
    luau tests/arena_scenarios.luau
    luau tests/arena_load.luau

The example ranks a four-pilot heat and prints the tied Cup leaders. The scenario suite checks edge cases such as ties, timeout scoring, disconnects and action ordering. The load exercise steps six scripted pilots across repeated Cups. It checks simulation behavior, not Roblox physics, networking, or device performance. No account, network access, API credential, or game asset is required.

## Layout

- src/server/Simulation/Rules.luau: shared scoring, eligibility and geometry functions.
- src/server/Arena.luau: phase state, player lifecycles and timestamped event processing.
- src/server/Simulation/: rules, movement and combat modules.
- src/shared/Config.luau: match and equipment settings for the example; store product configuration has been removed.
- tests/arena_harness.luau: test clock, vectors and fake players, character models and award callbacks. Read this to see the adapters used by Arena.new.

If integrating into Roblox Studio, provide your own server-side adapters and continue to validate inputs on the server. This repository deliberately omits the private game place, art and audio, client UI, live services, persistence implementation, purchases and build reports. It is not an official Roblox project.

## License

MIT for the code included here. The Luau CLI is a separately installed upstream tool and is not redistributed in this repository.
