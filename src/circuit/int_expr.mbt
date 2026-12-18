///|
/// An integer selector evaluated once when a switch runs.
pub(all) enum IntExpr {
  Constant(Int32)
  /// Read the latest measurement.
  Measurement(String)
  /// Each pair identifies a classical bit and its measurement key.
  Bits(ReadOnlyArray[(ClbitId, String)], signed~ : Bool)
}

///|
pub fn IntExpr::name(self : IntExpr) -> String {
  match self {
    Constant(n) => n.to_string()
    Measurement(key) => key.escape()
    Bits(bits, signed~) => {
      let ty = if signed { "int" } else { "uint" }
      ty + "(" + bits.iter().map(bit => bit.1).join(", ") + ")"
    }
  }
}

///|
pub fn IntExpr::evaluate(
  self : IntExpr,
  record : &MeasurementRecord,
) -> Int32 raise CircuitError {
  match self {
    Constant(n) => n
    Measurement(key) => measurement_value(record.latest(key))
    Bits(bits, signed~) => {
      let width = bits.length()
      guard width > 0 && width <= (if signed { 32 } else { 31 }) else {
        raise InvalidCondition("invalid switch target width")
      }
      let mut value = 0
      for i, (_, key) in bits {
        let digits = record.latest(key) catch {
          InvalidCondition(_) => continue
          e => raise e
        }
        guard digits is [digit] && digit is (0 | 1) else {
          raise InvalidCondition("expected a single bit for '\{key}'")
        }
        value = value | (digit << i)
      }
      let shift = 32 - width
      if signed {
        value << shift >> shift
      } else {
        value
      }
    }
  }
}

///|
fn measurement_value(digits : ArrayView[Int32]) -> Int32 raise CircuitError {
  if digits is [digit] {
    return digit
  }
  guard !digits.is_empty() else { raise InvalidCondition("empty measurement") }
  let mut value = 0
  for digit in digits {
    guard digit is (0 | 1) else {
      raise InvalidCondition("multi-target switch measurements must be binary")
    }
    guard value <= @int.MAX_VALUE >> 1 else {
      raise InvalidCondition("measurement value exceeds Int32")
    }
    value = (value << 1) | digit
  }
  value
}
