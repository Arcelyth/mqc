///|
/// A backend that samples a circuit.
pub(open) trait Sampler {
  /// Omitted repetitions means one shot.
  fn[Q : @circuit.Qid] run(Self, @circuit.Circuit[Q], repetitions? : Int32) -> SamplerResult raise
}
