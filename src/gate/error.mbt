///|
#derive(Debug)
pub(all) suberror GateError {
  /// A rotation angle must be finite.
  InvalidAngle(String)
  InvalidGate(String)
}

///|
pub extend GateError with Debug::{to_repr}
