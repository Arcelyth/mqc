///|
test "a classical bit can be registered by its identity" {
  let bit = @circuit.Clbit(7U)
  let other = @circuit.Clbit(2U)
  let registry = @circuit.Registry::new([bit])
  let extended = registry.add(other)
  assert_eq(bit.id(), 7U)
  assert_eq(extended.get(bit), Some(0))
  assert_eq(extended.get(other), Some(1))
  assert_eq(registry.get(other), None)
}
