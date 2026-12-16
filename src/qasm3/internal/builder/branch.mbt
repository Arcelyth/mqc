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
  if bits is Whole(r) {
    let ids = ReadOnlyArray::makei(bits.width(), i => clbit_id(bits.wire(i)))
    return Some(
      Register(r.name, ids, self.expected.map(@bigint.BigInt::from_int)),
    )
  }
  if bits.width() == 1 {
    return Some(Bit(clbit_id(bits.wire(0)), self.expected))
  }
  // A slice can span multiple registers. Compare its original bits in alias order.
  fn compare_bits(lo : Int32, hi : Int32) -> &@circuit.Condition {
    if hi - lo == 1 {
      let (r, i) = bits.at(lo)
      let expected = self.expected.map(v => {
        let shifted = if lo >= 31 { 0 } else { v >> lo }
        if hi == bits.width() {
          shifted
        } else {
          shifted & 1
        }
      })
      return BitTest::{ bits: Single(r, i), expected, }
    }
    let mid = lo + (hi - lo) / 2
    if self.expected is Some(_) {
      @circuit.MeasurementCondition::And(
        compare_bits(lo, mid),
        compare_bits(mid, hi),
      )
    } else {
      @circuit.MeasurementCondition::Or(
        compare_bits(lo, mid),
        compare_bits(mid, hi),
      )
    }
  }
  compare_bits(0, bits.width()).expression()
}
