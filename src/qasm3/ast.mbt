///|
/// Contains half-open UTF-16 offsets and token indices.
#derive(Eq)
pub(all) struct Span {
  start : Int32
  end : Int32
  first : Int32
  limit : Int32
}

///|
#inline
fn Span::source_range(self : Span) -> @builder.SourceRange {
  { start: self.start, end: self.end, }
}

///|
#inline
fn Span::build_error(self : Span, message : String) -> BuildError {
  Invalid(self.source_range(), message)
}

///|
pub(all) struct Spanned[T] {
  value : T
  span : Span
}

///|
pub(all) struct Program {
  source : String
  tokens : Array[Token]
  version : Spanned[StringView]?
  statements : Array[Spanned[Stmt]]
  span : Span
}

///|
pub fn Program::text(self : Program, span : Span) -> StringView {
  self.source[span.start:span.end]
}

///|
/// Convert a parsed program to a circuit.
/// Other than `stdgates.inc`, includes search the directories in `include_path` in order.
pub fn Program::to_circuit(
  self : Program,
  include_path~ : ArrayView[String] = [],
  max_wires~ : Int32 = 100_000,
  max_instructions~ : Int32 = 100_000,
) -> @circuit.Circuit[@circuit.Qubit] raise CircuitImportError {
  let sources = [(0, "", self.source)]
  Builder::build(self, sources, include_path, max_wires~, max_instructions~) catch {
    @builder.BuildError::Invalid(range, message) =>
      raise InvalidProgram(Diagnostic::from_sources(sources, range, message))
  }
}

///|
#derive(Eq)
pub(all) enum UnaryOp {
  Neg
  BitNot
  LogicalNot
}

///|
#derive(Eq)
pub(all) enum BinaryOp {
  Add
  Sub
  Mul
  Div
  Mod
  Pow
  Equal
  NotEqual
  Less
  Greater
  LessEqual
  GreaterEqual
  BitAnd
  BitOr
  BitXor
  LogicalAnd
  LogicalOr
  ShiftLeft
  ShiftRight
}

///|
#derive(Eq)
pub(all) enum AssignOp {
  Assign
  Add
  Sub
  Mul
  Div
  Mod
  Pow
  BitAnd
  BitOr
  BitXor
  BitNot
  ShiftLeft
  ShiftRight
}

///|
pub(all) enum Literal {
  Integer(StringView)
  Float(StringView)
  Imaginary(StringView)
  Boolean(Bool)
  Bits(StringView)
  Timing(StringView)
}

///|
pub(all) enum Expr {
  Identifier(StringView)
  HardwareQubit(StringView)
  Literal(Literal)
  Group(Spanned[Expr])
  Unary(Spanned[UnaryOp], Spanned[Expr])
  Binary(Spanned[BinaryOp], Spanned[Expr], Spanned[Expr])
  Call(Spanned[StringView], Spanned[Array[Spanned[Expr]]])
  Cast(Spanned[Type], Spanned[Expr])
  Index(Spanned[Expr], Spanned[IndexList])
  DurationOf(Spanned[Array[Spanned[Stmt]]])
}

///|
pub(all) struct Slice {
  start : Spanned[Expr]?
  step : Spanned[Expr]?
  stop : Spanned[Expr]?
}

///|
pub(all) enum IndexItem {
  Single(Spanned[Expr])
  Range(Spanned[Slice])
}

///|
pub(all) enum IndexList {
  Set(Array[Spanned[Expr]])
  Items(Array[IndexItem])
}

///|
pub(all) struct LValue {
  name : Spanned[StringView]
  indices : Array[Spanned[IndexList]]
}

///|
pub(all) enum Operand {
  Register(LValue)
  Hardware(StringView)
}

///|
pub(all) enum Value {
  Expression(Spanned[Expr])
  Measure(Spanned[Operand])
}

///|
pub(all) enum Initializer {
  Value(Spanned[Value])
  ArrayLiteral(Array[Spanned[Initializer]])
}

///|
pub(all) enum Type {
  Bit(Spanned[Expr]?)
  Int(Spanned[Expr]?)
  UInt(Spanned[Expr]?)
  Float(Spanned[Expr]?)
  Angle(Spanned[Expr]?)
  Bool
  Duration
  Stretch
  Complex(Spanned[Type]?)
  Qubit(Spanned[Expr]?)
  ArrayType(Spanned[Type], Array[Spanned[Expr]])
  ArrayReference(Access, Spanned[Type], Dimensions)
  CReg(Spanned[Expr]?)
  QReg(Spanned[Expr]?)
}

///|
pub(all) enum Access {
  ReadOnly
  Mutable
}

///|
pub(all) enum Dimensions {
  Sizes(Array[Spanned[Expr]])
  Rank(Spanned[Expr])
}

///|
pub(all) struct Parameter {
  ty : Spanned[Type]
  name : Spanned[StringView]
}

///|
pub(all) enum CalParameter {
  Formal(Parameter)
  Fixed(Spanned[Expr])
}

///|
pub(all) enum GateModifier {
  Inverse
  Power(Spanned[Expr])
  Control(Spanned[Expr]?)
  NegativeControl(Spanned[Expr]?)
}

///|
pub(all) struct GateApplication {
  modifiers : Array[Spanned[GateModifier]]
  name : Spanned[StringView]
  arguments : Spanned[Array[Spanned[Expr]]]?
  duration : Spanned[Expr]?
  operands : Array[Spanned[Operand]]
}

///|
pub(all) struct GateDefinition {
  name : Spanned[StringView]
  parameters : Array[Spanned[StringView]]
  qubits : Array[Spanned[StringView]]
  body : Spanned[Array[Spanned[Stmt]]]
}

///|
pub(all) struct Subroutine {
  name : Spanned[StringView]
  parameters : Array[Spanned[Parameter]]
  result : Spanned[Type]?
  body : Spanned[Array[Spanned[Stmt]]]
}

///|
pub(all) struct Calibration {
  target : Spanned[StringView]
  parameters : Array[Spanned[CalParameter]]
  operands : Array[Spanned[StringView]]
  result : Spanned[Type]?
  body : Spanned[StringView]
}

///|
pub(all) enum Iteration {
  Set(Array[Spanned[Expr]])
  Range(Spanned[Slice])
  Expression(Spanned[Expr])
}

///|
pub(all) enum SwitchArm {
  Case(Array[Spanned[Expr]], Spanned[Array[Spanned[Stmt]]])
  Default(Spanned[Array[Spanned[Stmt]]])
}

///|
pub(all) struct Annotation {
  name : Spanned[StringView]
  payload : Spanned[StringView]?
}

///|
pub(all) enum Stmt {
  Scope(Array[Spanned[Stmt]])
  Annotated(Array[Spanned[Annotation]], Spanned[Stmt])
  Pragma(Spanned[StringView])
  Include(Spanned[StringView])
  CalibrationGrammar(Spanned[StringView])
  Alias(Spanned[StringView], Array[Spanned[Expr]])
  Assignment(Spanned[LValue], Spanned[AssignOp], Spanned[Value])
  Barrier(Array[Spanned[Operand]])
  Box(Spanned[Expr]?, Spanned[Array[Spanned[Stmt]]])
  Break
  Continue
  End
  Return(Spanned[Value]?)
  If(Spanned[Expr], Spanned[Stmt], Spanned[Stmt]?)
  While(Spanned[Expr], Spanned[Stmt])
  For(Spanned[Type], Spanned[StringView], Spanned[Iteration], Spanned[Stmt])
  Switch(Spanned[Expr], Array[Spanned[SwitchArm]])
  Reset(Spanned[Operand])
  Delay(Spanned[Expr], Array[Spanned[Operand]])
  Measure(Spanned[Operand], Spanned[LValue]?)
  GateCall(GateApplication)
  GateDef(GateDefinition)
  Def(Subroutine)
  Extern(Spanned[StringView], Array[Spanned[Type]], Spanned[Type]?)
  Cal(Spanned[StringView])
  Defcal(Calibration)
  ClassicalDecl(Spanned[Type], Spanned[StringView], Spanned[Initializer]?)
  QuantumDecl(Spanned[Type], Spanned[StringView])
  LegacyDecl(Spanned[Type], Spanned[StringView])
  Constant(Spanned[Type], Spanned[StringView], Spanned[Initializer])
  Input(Spanned[Type], Spanned[StringView])
  Output(Spanned[Type], Spanned[StringView])
  Expression(Spanned[Expr])
}
