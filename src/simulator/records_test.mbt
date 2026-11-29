///|
test "repeated measurements are grouped and counted by key" {
  let a = @circuit.QubitId(0U)
  let b = @circuit.QubitId(1U)
  let circuit = @circuit.Circuit::from_op([
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::X)),
      [a],
    ),
    @circuit.measure([a, b], key="pair"),
    @circuit.measure([b], key="flag"),
    @circuit.measure([b, a], key="pair"),
  ])
  let simulator = @simulator.StateVectorSimulator::new()
  let records = simulator.run(circuit, repetitions=2).records
  assert_eq(records.for_key("pair"), [[[1, 0], [0, 1]], [[1, 0], [0, 1]]])
  assert_true(records.histogram("pair") == Map([([1, 0], 2), ([0, 1], 2)]))
  assert_eq(records.for_key("flag"), [[[0]], [[0]]])
}
