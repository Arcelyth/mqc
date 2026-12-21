///|
/// Keep the addresses in use so assigning a qubit never scans the whole circuit.
priv struct PhysicalQubits[Q] {
  addresses : @hashmap.HashMap[Q, UInt32]
  used : @hashset.HashSet[UInt32]
}

///|
fn[Q] PhysicalQubits::empty() -> PhysicalQubits[Q] {
  { addresses: @hashmap.empty(), used: @hashset.empty(), }
}

///|
fn[Q : Qid] PhysicalQubits::assign(
  self : PhysicalQubits[Q],
  qubit : Q,
  address : UInt32,
) -> PhysicalQubits[Q] raise CircuitError {
  if self.addresses.get(qubit) is Some(previous) {
    guard previous == address else {
      raise InvalidState("qubit already has a different physical address")
    }
    return self
  }
  guard !self.used.contains(address) else {
    raise InvalidState("physical qubit \{address} is already assigned")
  }
  {
    addresses: self.addresses.insert(qubit, address),
    used: self.used.insert(address),
  }
}

///|
fn[Q : Qid] PhysicalQubits::merge(
  self : PhysicalQubits[Q],
  other : PhysicalQubits[Q],
) -> PhysicalQubits[Q] raise CircuitError {
  if self.addresses.is_empty() {
    return other
  }
  let mut result = self
  for (q, address) in other.addresses.iter() {
    result = result.assign(q, address)
  }
  result
}
