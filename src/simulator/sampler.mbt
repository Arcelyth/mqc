///|
/// A backend that samples a circuit.
pub(open) trait Sampler {
  /// Omitted repetitions means one shot.
  fn[Q : @circuit.Qid] run(Self, @circuit.Circuit[Q], repetitions? : Int32) -> SamplerResult raise
  /// Sample once per binding. Each binding uses the supplied shot count.
  fn[Q : @circuit.Qid] run_sweep(
    Self,
    @circuit.Circuit[Q],
    &@circuit.Sweepable,
    repetitions? : Int32,
  ) -> Array[Result[SamplerResult, Error]] = _
}

///|
impl Sampler with fn run_sweep(self, circuit, sweep, repetitions?) {
  execute_sweep(circuit, sweep, bound => Sampler::run(self, bound, repetitions?))
}
