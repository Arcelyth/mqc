# Changelog

This file records notable changes to MQC.

## [Unreleased]

## [0.2.1] - 2026-11-30

### Added

- Import OpenQASM 2.0 circuits with `@qasm2.loads`. The importer provides
  `qelib1.inc` and accepts a resolver for other includes. Parse errors report
  the line and column.
- Export supported qubit circuits as OpenQASM 2.0 with `@qasm2.serialize`.
- Add an [example that loads and simulates an OpenQASM 2.0 Bell circuit](examples/load_qasm2).

## [0.2.0] - 2026-11-29

### Added

- Export the `Qubit`, `Qudit`, and `Clbit` aliases from `@mqc`.
- Register classical operands with `Clbit` and bind symbolic parameters in a
  circuit's global phase.
- Add `Matrix` and `Tensor` types to `@maths`.
- Add the [Deutsch algorithm example](examples/deutsch).

### Changed

- Pass a `Circuit` directly to `run`, `simulate`, `simulate_steps`, and
  `simulate_batch`. Custom `Sampler` implementations now accept a generic
  `Circuit[Q]`.
- Bind an `Operation` to wires with `Instruction::new(operation, qubits)`.
  Gate and measurement helpers now return instructions, and circuit builders
  accept those instructions.
- Move gates to `Arcelyth/mqc/gate`. Use `Gate::standard` for a `StandardGate`
  and the `Gate` constructors for custom unitaries.
- Move channels to `Arcelyth/mqc/qinfo`. Supply complex matrices to
  `Channel::kraus` and probability–matrix pairs to `Channel::mixture`.
  Channel matrices use the first operand as the least significant bit.
- Move execution kernel selection into the simulator.
- Store qubit and qudit identifiers as `UInt32` values.

### Removed

- `Program` and `Circuit::compile()`.
- The `Effect` trait and the public kernel traits.
- `ParamBinding` and the `params` field on simulation results.

## [0.1.6] - 2026-11-23

### Added

- Classical conditions, conditional branches, counted loops, and bounded while
  loops.
- Per-target noise models, mixed-unitary channels, and Pauli noise helpers.
- Examples for teleportation, custom conditions, noise, and measurement output.

## [0.1.3] - 2026-11-17

### Added

- Density-matrix simulation and mixed-state preparation.
- Optional initial states for simulation.

### Changed

- Move simulator state types into `Arcelyth/mqc/simulator/states`.

## [0.1.2] - 2026-11-15

### Added

- A generic simulator backend interface with step callbacks and batch execution.

### Changed

- Pass a compiled `Program` to the state-vector simulator. Simulation returns a
  trial containing the final state and measurement records.

## [0.1.1] - 2026-11-14

### Added

- Circuit construction with standard and custom gates, quantum channels, and
  measurement.
- State-vector simulation, shot sampling, and a Bell-state example.

[Unreleased]: #unreleased
[0.2.1]: https://mooncakes.io/docs/Arcelyth/mqc@0.2.1
[0.2.0]: https://mooncakes.io/docs/Arcelyth/mqc@0.2.0
[0.1.6]: https://mooncakes.io/docs/Arcelyth/mqc@0.1.6
[0.1.3]: https://mooncakes.io/docs/Arcelyth/mqc@0.1.3
[0.1.2]: https://mooncakes.io/docs/Arcelyth/mqc@0.1.2
[0.1.1]: https://mooncakes.io/docs/Arcelyth/mqc@0.1.1
