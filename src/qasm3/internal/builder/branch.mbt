///|
/// Evaluates an if condition using the latest measurement recorded for each selected classical bit. A bit reads as 0 until it has been measured.
pub(all) struct BitTest {
  bits : Selection
  /// An absent value tests whether any selected bit is set.
  expected : Int32?
}

///|
pub impl @circuit.Condition for BitTest with fn evaluate(self, record) {
  let mut expected = self.expected.unwrap_or(0)
  for lane in 0..<self.bits.width() {
    let digit = record.latest(self.bits.key(lane))[0] catch {
        @circuit.CircuitError::InvalidCondition(_) => 0
        e => raise e
      }
    if self.expected is Some(_) {
      if digit != (expected & 1) {
        return false
      }
      expected = expected >> 1
    } else if digit != 0 {
      return true
    }
  }
  self.expected is Some(_) && expected == 0
}

///|
pub impl @circuit.Condition for BitTest with fn expression(self) {
  let bits = self.bits
  if bits.index is Some(_) {
    return Some(Bit(clbit_id(bits.wire(0)), self.expected))
  }
  let ids = ReadOnlyArray::makei(bits.width(), i => clbit_id(bits.wire(i)))
  Some(
    Register(
      bits.register.name,
      ids,
      self.expected.map(@bigint.BigInt::from_int),
    ),
  )
}
