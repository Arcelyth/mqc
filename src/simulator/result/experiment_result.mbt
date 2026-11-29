///|
/// One execution's result.
struct ExperimentResult {
  /// Display name of the submitted circuit.
  circuit_name : String
  /// Ordered input dimensions.
  shape : @maths.Shape
  /// Explicitly saved values from a successful experiment.
  outputs : ResultData
  /// Error cause when current experiment failed.
  failure : Error?
}

///|
/// Record a successful circuit execution with its requested outputs.
pub fn[Q : @circuit.Qid] ExperimentResult::completed(
  circuit : @circuit.Circuit[Q],
  data : ResultData,
  name~ : String = "circuit",
) -> ExperimentResult raise @maths.ShapeError {
  {
    circuit_name: name,
    shape: @maths.Shape::new(circuit.dim()),
    outputs: data,
    failure: None,
  }
}

///|
/// Return the input circuit's display name.
pub fn ExperimentResult::name(self : ExperimentResult) -> String {
  self.circuit_name
}

///|
pub fn ExperimentResult::dim(self : ExperimentResult) -> Array[UInt32] {
  self.shape.to_array()
}

///|
/// Report whether current experiment completed.
pub fn ExperimentResult::is_completed(self : ExperimentResult) -> Bool {
  self.failure is None
}

///|
/// Return Completed or Error for current experiment.
pub fn ExperimentResult::status(self : ExperimentResult) -> ExecutionStatus {
  if self.is_completed() {
    Completed
  } else {
    Error
  }
}

///|
/// Return current experiment's immutable named output collection.
pub fn ExperimentResult::data(self : ExperimentResult) -> ResultData {
  self.outputs
}

///|
pub fn[Q : @circuit.Qid] ExperimentResult::failed(
  circuit : @circuit.Circuit[Q],
  error : Error,
  name~ : String = "circuit",
) -> ExperimentResult raise @maths.ShapeError {
  {
    circuit_name: name,
    shape: @maths.Shape::new(circuit.dim()),
    outputs: ResultData::new(),
    failure: Some(error),
  }
}

///|
pub fn ExperimentResult::error(self : ExperimentResult) -> Error? {
  self.failure
}
