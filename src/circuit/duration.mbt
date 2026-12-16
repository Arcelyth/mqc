///|
/// An elapsed time in hardware ticks or a physical unit.
/// The length of one tick depends on the device.
#derive(Eq, Debug)
pub(all) enum Duration {
  Dt(UInt64)
  Ns(Double)
  Us(Double)
  Ms(Double)
  S(Double)
}

///|
fn Duration::validate(self : Duration) -> Unit raise CircuitError {
  match self {
    Dt(_) => ()
    Ns(n) | Us(n) | Ms(n) | S(n) =>
      if !n.is_finite() || n < 0.0 {
        raise InvalidState("duration must be finite and nonnegative")
      }
  }
}

///|
pub impl Show for Duration with fn output(self, logger) {
  match self {
    Dt(n) => logger.write_string("\{n}dt")
    Ns(n) => logger.write_string("\{n}ns")
    Us(n) => logger.write_string("\{n}us")
    Ms(n) => logger.write_string("\{n}ms")
    S(n) => logger.write_string("\{n}s")
  }
}
