# Changelog

This file records notable changes to MQC.

## [Unreleased]

## [0.2.6] - 2026-12-31

### Added

- Decompose standard gates with `Instruction::decompose` and
  `Circuit::decompose`. Use `@transformer.transform_basis` with a
  `BasisGateSet` to express a circuit in a chosen set of gates.
- Build reusable circuits with `@circuit.qft`, `@circuit.qpe`,
  `@circuit.grover_diffusion`, and `@circuit.grover_operator`.
- Select a branch with `Circuit::switch` using an integer, a measurement
  result, or a group of classical bits. Both simulators execute the selected
  branch and support an optional default case.
- Add delays with `@mqc.delay` and group instructions with `Circuit::box`.
  OpenQASM 3 import and export preserve delays, box durations, and switch
  cases. Ideal simulation executes the box contents and ignores elapsed time.
- Import and export OpenQASM 3 programs that mix physical qubits such as
  `$0` with declared qubits. Use `Circuit::set_physical_qubit` and
  `Circuit::physical_qubit` to assign and inspect hardware addresses.
- Import OpenQASM 3 `let` aliases, slices, index sets, and concatenated
  registers. Iterate over arrays, bit registers, and explicit sets with `for`.
- Expand OpenQASM 3 subroutines with local assignments, early returns,
  and readonly or mutable references to multidimensional arrays.
- Evaluate OpenQASM 3 constant expressions with wide integers, fixed-width
  angles, and complex numbers. Support explicit casts and bit slicing.
- Add examples for [loading OpenQASM 3](examples/load_qasm3), [gate decomposition](examples/gate_decomposition), [Grover search](examples/grover), [Shor](examples/shor).

### Changed

- Replace the OpenQASM 2 `resolve_include` callback with `include_path`.
  Both importers search the listed directories in order, including for
  nested includes. The default search path is empty. The built-in
  `qelib1.inc` and `stdgates.inc` remain available.

### Fixed

- Keep sums of repeated symbolic global phases shallow enough to re-import
  without exceeding the parser's nesting limit.

## [0.2.3] - 2026-12-14

### Added

- Parse OpenQASM 3.0 and 3.1 with `@qasm3.parse`. Build a circuit from the
  syntax tree with `Program::to_circuit` or directly from source with
  `@qasm3.loads`. The importer expands user-defined gates and register calls.
- Export circuits as OpenQASM 3.0 with `@qasm3.serialize`. Import and export
  support symbolic angles, global phases, gate modifiers, measurements,
  reset, barriers, nested branches, and `for` and `while` loops.
- Use symbolic expressions as angles in `rx`, `ry`, and `rz`. Inspect
  expressions through `ParamExpr` and `ParamOp`.
- Run parameter sweeps with `run_sweep` and `simulate_sweep` on both
  simulators. Each binding produces its own result or error.
- Track named quantum and classical registers with `RegisterData`,
  `Circuit::qregs`, and `Circuit::cregs`. Inspect conditions on bits,
  registers, and measurement results with `ConditionExpr`.
- Use `Circuit::for_each` for loops with a different body per iteration.
  Both simulators support `break` and `continue` in nested loops.
- Preserve named registers, barriers, and opaque gate calls when reading
  and writing OpenQASM 2.0. Simulators skip barriers and report an error
  if execution reaches an opaque gate.

### Changed

- `Circuit::bind` accepts a single parameter-value pair, an array of pairs,
  or a map through `ParameterBindings`.
- `StandardGate::matrix` and `Kernel::from_gate` can now raise `GateError`
  for unbound or invalid angles.
- Rename `@qasm2.SerializeError` to `@qasm2.ExportError`. The exporter
  reports invalid or conflicting user-defined names without renaming them.

### Fixed

- Round-trip OpenQASM 2.0 conditional gates across whole registers,
  including custom gates that contain barriers.
- Evaluate a conditional register measurement once, even when it writes
  to the register being tested. Separate conditional measurements still
  evaluate their conditions independently.
- Preserve parameter and register names when exporting symbolic rotations
  would otherwise introduce a name conflict with `stdgates.inc`.

### Removed

- Remove the public `@qasm2.Parser` type. Use `@qasm2.loads` to parse a
  circuit with optional include resolution and expansion limits.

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
[0.2.6]: https://mooncakes.io/docs/Arcelyth/mqc@0.2.6
[0.2.3]: https://mooncakes.io/docs/Arcelyth/mqc@0.2.3
[0.2.1]: https://mooncakes.io/docs/Arcelyth/mqc@0.2.1
[0.2.0]: https://mooncakes.io/docs/Arcelyth/mqc@0.2.0
[0.1.6]: https://mooncakes.io/docs/Arcelyth/mqc@0.1.6
[0.1.3]: https://mooncakes.io/docs/Arcelyth/mqc@0.1.3
[0.1.2]: https://mooncakes.io/docs/Arcelyth/mqc@0.1.2
[0.1.1]: https://mooncakes.io/docs/Arcelyth/mqc@0.1.1
