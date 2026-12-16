///|
pub using @circuit {
  type CircuitError,
  trait Qid,
  trait Condition,
  type ConditionExpr,
  type RegisterData,
  trait NoiseModel,
  trait MeasurementRecord,
  type MeasurementCondition,
  type QubitId,
  // Alias of QubitId.
  type Qubit,
  type QuditId,
  // Alias of QuditId.
  type Qudit,
  type Operation,
  type Duration,
  type ControlFlow,
  type ClbitId,
  // Alias of ClbitId.
  type Clbit,
  type Circuit,
  type Instruction,
  type Box,
  type IfElse,
  type ForLoop,
  type WhileLoop,
  type Parameter,
  type ParamExpr,
  trait ParameterBindings,
  trait Sweepable,
}

///|
pub using @qinfo {type Channel, type ChannelError}

///|
pub using @gate {
  type Gate,
  type GateError,
  trait RotationAngle,
  type StandardGate,
  type UnitaryGate,
}

///|
pub using @maths {type Complex}

///|
pub using @simulator {
  type ShapeError,
  type SimulatorError,
  type StateError,
  type StateVector,
  type DensityMatrix,
  type DensityMatrixState,
  type DensityMatrixSimulator,
  trait ResultValue,
  type ExecutionResult,
  type ExperimentResult,
  type ExecutionStatus,
  type ResultData,
  type ResultError,
  type Simulator,
  trait SimulationState,
  type SimulationStateBase,
  type StepResult,
  type TrialResult,
  type StateVectorState,
  trait Sampler,
  type StateVectorSimulator,
  type MeasurementRecords,
  type SamplerResult,
}
