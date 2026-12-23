///|
/// Keep signed intermediate values until a delay or box consumes them.
enum TimeValue {
  Ticks(@bigint.BigInt)
  Physical(Double, TimeUnit)
}

///|
priv enum TimeUnit {
  Ns
  Us
  Ms
  S
}

///|
fn TimeUnit::nanoseconds(self : TimeUnit) -> Double {
  match self {
    Ns => 1.0
    Us => 1.0e3
    Ms => 1.0e6
    S => 1.0e9
  }
}

///|
pub fn TimeValue::duration(
  self : TimeValue,
  span : SourceRange,
) -> @circuit.Duration raise BuildError {
  match self {
    Ticks(n) => {
      guard n >= 0N && n.bit_length() <= 64 else {
        raise Invalid(span, "hardware tick count must fit in UInt64")
      }
      Dt(n.to_uint64())
    }
    Physical(n, unit) => {
      guard n.is_finite() && n >= 0.0 else {
        raise Invalid(span, "duration must be finite and nonnegative")
      }
      match unit {
        Ns => Ns(n)
        Us => Us(n)
        Ms => Ms(n)
        S => S(n)
      }
    }
  }
}

///|
impl Neg for TimeValue with fn neg(self) {
  match self {
    Ticks(n) => Ticks(-n)
    Physical(n, u) => Physical(-n, u)
  }
}

///|
fn TimeValue::combine(
  self : TimeValue,
  op : ArithmeticOp,
  other : TimeValue,
  span : SourceRange,
) -> NumericExpr raise BuildError {
  fn ratio(a : Double, b : Double) -> NumericExpr raise BuildError {
    guard b != 0.0 else { raise Invalid(span, "division by zero") }
    let value = a / b
    guard value.is_finite() else {
      raise Invalid(span, "duration ratio must be finite")
    }
    Fixed({ value: @circuit.ParamExpr::constant(value), integer: false, })
  }
  guard op is (Add | Sub | Div) else {
    raise Invalid(span, "invalid duration arithmetic")
  }
  match (self, other) {
    (Ticks(a), Ticks(b)) => {
      if op is Div {
        return ratio(a.to_double(), b.to_double())
      }
      Time(Ticks(if op is Add { a + b } else { a - b }), span)
    }
    (Physical(x, u), Physical(y, v)) => {
      // Use the finer unit so that whole nanoseconds stay exact.
      let unit = if u.nanoseconds() <= v.nanoseconds() { u } else { v }
      let a = x * (u.nanoseconds() / unit.nanoseconds())
      let b = y * (v.nanoseconds() / unit.nanoseconds())
      if op is Div {
        return ratio(a, b)
      }
      Time(Physical(if op is Add { a + b } else { a - b }, unit), span)
    }
    _ =>
      raise Invalid(
        span, "cannot convert hardware ticks without a device clock period",
      )
  }
}

///|
fn TimeValue::scale(
  self : TimeValue,
  factor : Double,
  divide : Bool,
  span : SourceRange,
) -> TimeValue raise BuildError {
  if divide && factor == 0.0 {
    raise Invalid(span, "division by zero")
  }
  match self {
    Physical(n, unit) =>
      Physical(if divide { n / factor } else { n * factor }, unit)
    Ticks(n) => {
      let (num, den) = decimal_ratio(factor, span)
      let dividend = n * (if divide { den } else { num })
      let divisor = if divide { num } else { den }
      guard dividend % divisor == 0N else {
        raise Invalid(span, "expected a whole number of hardware ticks")
      }
      Ticks(dividend / divisor)
    }
  }
}

///|
pub fn TimeValue::compare_time(
  self : TimeValue,
  other : TimeValue,
  span : SourceRange,
) -> Int32 raise BuildError {
  match self.combine(Sub, other, span) {
    Time(Ticks(n), _) => n.compare(0N)
    Time(Physical(n, _), _) => n.compare(0.0)
    _ => raise Invalid(span, "expected a duration difference")
  }
}
