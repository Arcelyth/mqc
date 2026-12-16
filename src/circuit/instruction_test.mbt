///|
test "instruction copies its targets and classical bits" {
  let q = @circuit.QubitId(3U)
  let bit = @circuit.ClbitId(8U)
  let targets = [q]
  let clbits = [bit]
  let inst = @circuit.Instruction::new(
    @circuit.measure(targets).operation(),
    targets,
    clbits~,
  )
  targets[0] = @circuit.QubitId(0U)
  clbits[0] = @circuit.ClbitId(0U)
  assert_eq(inst.targets(), [q])
  assert_eq(inst.clbits(), [bit])
}
