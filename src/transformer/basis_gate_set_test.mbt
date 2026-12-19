///|
test "adding gates preserves the original basis and matches across gate types" {
  let base = @transformer.BasisGateSet::new().add("rz")
  let extended = base.add(@gate.Gate::standard(CX))
  assert_false(base.contains(@gate.StandardGate::CX))
  assert_true(extended.contains("cx"))
  assert_true(extended.contains(@gate.Gate::standard(RZ(0.7))))
}
