///|
using @builder {
  type Register,
  type CircuitGate,
  type NumberValue,
  type BitTest,
  type BuildError,
  type GateStep,
  type Modifiers,
  type NumericExpr,
  type ResolvedCall,
  type Selection,
  type WireKind,
}

///|
/// Load an executable qubit circuit from OpenQASM 3 source.
/// The limits bound circuit wires and work spent expanding gate calls.
pub fn loads(
  source : String,
  max_wires~ : Int32 = 100_000,
  max_instructions~ : Int32 = 100_000,
) -> @circuit.Circuit[@circuit.Qubit] raise CircuitImportError {
  let program = parse(source) catch { Syntax(d) => raise InvalidProgram(d) }
  program.to_circuit(max_wires~, max_instructions~)
}

///|
pub(all) enum Binding {
  Wires(Register)
  Alias(Selection)
  Gate(CircuitGate)
  Constant(NumberValue)
  Duration(@builder.TimeValue)
}

///|
priv struct Builder {
  symbols : SymbolTable
  ops : Array[@circuit.Instruction[@circuit.Qubit]]
  physical : Map[UInt32, Register]
  mut virtual_count : Int32
  mut nc : Int32
  phases : Array[@circuit.ParamExpr]
  max_wires : Int32
  budget : @builder.Budget
}

///|
fn Builder::build(
  program : Program,
  max_wires~ : Int32 = 100_000,
  max_instructions~ : Int32 = 100_000,
) -> @circuit.Circuit[@circuit.Qubit] raise BuildError {
  let b : Builder = {
    symbols: SymbolTable::new(),
    ops: [],
    physical: {},
    virtual_count: 0,
    nc: 0,
    phases: [],
    max_wires,
    budget: @builder.Budget::new(max_instructions),
  }
  guard max_wires >= 0 && max_instructions >= 0 else {
    raise program.span.build_error("circuit limits must be nonnegative")
  }

  // Check version.
  if program.version is Some(v) && !(v.value is ("3" | "3.0" | "3.1")) {
    raise v.span.build_error("unsupported OpenQASM version")
  }
  for stmt in program.statements {
    b.global_statement(stmt)
  }
  // Build circuit.
  try {
    let qubits = Array::makei(b.qubit_count(), @builder.qubit_id)
    let clbits = Array::makei(b.nc, @builder.clbit_id)
    let circuit = @circuit.Circuit::new(
      qubits,
      clbits~,
      qregs=b.registers(Quantum, qubits),
      cregs=b.registers(Classical, clbits),
    )
    for address, r in b.physical {
      circuit.set_physical_qubit(qubits[r.base], address)
    }
    circuit.extend_ops(b.ops)
    circuit.set_global_phase(phase_sum(b.phases[:]))
    circuit
  } catch {
    e => raise program.span.build_error(@debug.to_string(e))
  }
}

///|
fn Builder::qubit_count(b : Builder) -> Int32 {
  b.virtual_count + b.physical.length()
}

///|
fn Builder::hardware_qubit(
  b : Builder,
  text : StringView,
  span : Span,
) -> Selection raise BuildError {
  let address = @string.parse_uint(text[1:], radix=10) catch {
    _ => raise span.build_error("hardware qubit address exceeds UInt32")
  }
  if b.physical.get(address) is Some(r) {
    return Single(r, 0)
  }
  let base = b.qubit_count()
  guard base < b.max_wires - b.nc else {
    raise span.build_error("wire limit exceeded")
  }
  let r : Register = {
    kind: Quantum,
    base,
    size: 1,
    scalar: true,
    name: text.to_owned(),
  }
  b.physical[address] = r
  Single(r, 0)
}

///|
fn[I] Builder::registers(
  self : Builder,
  kind : WireKind,
  wires : Array[I],
) -> @circuit.RegisterData[I] {
  let mut data = @circuit.RegisterData::new()
  for symbol in self.symbols.entries.values() {
    if symbol is Decl(Wires(r)) && r.kind == kind && !r.scalar {
      data = data.add(
        r.name,
        ReadOnlyArray::from_array(wires[r.base:r.base + r.size]),
      )
    }
  }
  data
}

///|
fn Builder::global_statement(
  b : Builder,
  stmt : Spanned[Stmt],
) -> Unit raise BuildError {
  match stmt.value {
    Include(path) => {
      guard path.value is ("\"stdgates.inc\"" | "'stdgates.inc'") else {
        raise path.span.build_error("unsupported include \{path.value}")
      }
      for (name, gate) in @builder.standard_gates {
        b.symbols.bind({ value: name[:], span: path.span, }, Decl(Gate(gate)))
      }
    }
    QuantumDecl(ty, name) | LegacyDecl(ty, name) => ignore(b.register(ty, name))
    ClassicalDecl(ty, name, init) if !(ty.value is Duration) => {
      let target = b.register(ty, name)
      if init is Some(i) {
        guard i.value is Value({ value: Measure(source), .. }) else {
          raise i.span.build_error("expected a measurement initializer")
        }
        b.measure(source, Some(target))
      }
    }
    Input(ty, name) => {
      guard b.resolve_type(ty) is (Float(_) | Angle(_)) else {
        raise ty.span.build_error("expected a float or angle input")
      }
      let param = @circuit.Parameter::new(name.value.to_owned())
      b.symbols.bind(
        name,
        Decl(Constant({ value: param.expr(), integer: false, })),
      )
    }
    GateDef(def) => b.define_gate(def)
    _ => b.statement(stmt)
  }
}

///|
fn Builder::statement(
  b : Builder,
  stmt : Spanned[Stmt],
) -> Unit raise BuildError {
  match stmt.value {
    ClassicalDecl(ty, name, init) if ty.value is Duration =>
      b.symbols.bind(name, Decl(b.constant_binding(ty, init)))
    Constant(ty, name, init) =>
      b.symbols.bind(name, Const(b.constant_binding(ty, Some(init))))
    Alias(name, parts) =>
      b.symbols.bind(name, Decl(Alias(b.resolve_alias(name, parts))))
    Assignment(target, op, value) => {
      guard op.value is Assign && value.value is Measure(source) else {
        raise stmt.span.build_error(
          "only measurement assignments are supported",
        )
      }
      b.measure(source, Some(b.select(target.value, Classical)))
    }
    Measure(source, target) =>
      b.measure(source, target.map(t => b.select(t.value, Classical)))
    Reset(source) => b.reset(source)
    Barrier(operands) => {
      let wires = b.directive_wires(operands, b.qubit_count())
      if !wires.is_empty() {
        b.budget.reserve(1, stmt.span.source_range())
        b.emit(Barrier, wires.map(@builder.qubit_id), stmt.span)
      }
    }
    Delay(expr, operands) => {
      let duration = b.duration(expr)
      let wires = b.directive_wires(
        operands,
        b.qubit_count(),
        reject_duplicates=true,
      )
      b.budget.reserve(1, stmt.span.source_range())
      b.emit(Delay(duration), wires.map(@builder.qubit_id), stmt.span)
    }
    GateCall(call) => b.apply(call)
    Scope(_) => b.block(stmt)
    Box(width, body) => {
      let duration = width.map(expr => b.duration(expr))
      b.budget.reserve(1, stmt.span.source_range())
      let circuit = b.scope_body(body)
      b.append_block(stmt.span, c => c.box(circuit, duration?))
    }
    Break | Continue => {
      guard b.symbols.scope.in_loop() else {
        raise stmt.span.build_error("loop jump outside a loop")
      }
      b.budget.reserve(1, stmt.span.source_range())
      let jump : @circuit.ControlFlow[@circuit.Qubit] = if stmt.value is Break {
        Break
      } else {
        Continue
      }
      b.emit(ControlFlow(jump), [], stmt.span)
    }
    Switch(cond, arms) => b.switch(cond, arms)
    If(cond, yes, no) => b.branch(cond, yes, no)
    For(ty, name, domain, body) => b.for_loop(ty, name, domain, body)
    While(cond, body) => b.while_loop(cond, body)
    _ => raise stmt.span.build_error("unsupported circuit statement")
  }
}

///|
fn Builder::duration(
  b : Builder,
  expr : Spanned[Expr],
) -> @circuit.Duration raise BuildError {
  guard b.numeric_expr(expr, 0) is Time(value, _) else {
    raise expr.span.build_error("expected a duration")
  }
  value.duration(expr.span.source_range())
}

///|
fn Builder::resolve_type(
  b : Builder,
  ty : Spanned[Type],
) -> @semantic.Type raise BuildError {
  resolve_type(ty, expr => b.integer(expr, constant=true))
}

///|
fn Builder::register(
  b : Builder,
  ty : Spanned[Type],
  name : Spanned[StringView],
) -> Selection raise BuildError {
  let (kind, width) : (WireKind, Int32?) = match b.resolve_type(ty) {
    Qubit(w) => (Quantum, w)
    Bit(w) => (Classical, w)
    _ => raise ty.span.build_error("expected a qubit or bit declaration")
  }
  let size = width.unwrap_or(1)
  guard size <= b.max_wires - b.qubit_count() - b.nc else {
    raise ty.span.build_error("wire limit exceeded")
  }
  let base = if kind == Quantum { b.qubit_count() } else { b.nc }
  let r : @builder.Register = {
    kind,
    base,
    size,
    name: name.value.to_owned(),
    scalar: width is None,
  }
  b.symbols.bind(name, Decl(Wires(r)))
  if kind == Quantum {
    b.virtual_count += size
  } else {
    b.nc += size
  }
  if r.scalar {
    Single(r, 0)
  } else {
    Whole(r)
  }
}

///|
/// Measuring a single qubit produces a scalar bit. Measuring a register
/// produces a bit register of the same length.
fn bit_type(wires : Selection) -> @semantic.Type {
  if wires is Single(_, _) {
    Bit(None)
  } else {
    Bit(Some(wires.width()))
  }
}

///|
fn Builder::measure(
  b : Builder,
  source : Spanned[Operand],
  target : Selection?,
) -> Unit raise BuildError {
  let qs = b.operand(source)
  let width = qs.width()
  if target is Some(t) && !bit_type(qs).can_assign_to(bit_type(t)) {
    raise source.span.build_error("measurement widths must match")
  }
  b.budget.reserve(width, source.span.source_range())
  for lane in 0..<width {
    let qubits = [@builder.qubit_id(qs.wire(lane))]
    let op = try {
      match target {
        Some(t) => {
          let m = @circuit.measure(qubits, key=t.key(lane))
          @circuit.Instruction::new(m.operation(), qubits, clbits=[
            @builder.clbit_id(t.wire(lane)),
          ])
        }
        None => @circuit.measure(qubits, key="$measure[\{qs.wire(lane)}]")
      }
    } catch {
      e => raise source.span.build_error(@debug.to_string(e))
    }
    b.ops.push(op)
  }
}

///|
fn Builder::reset(
  b : Builder,
  source : Spanned[Operand],
) -> Unit raise BuildError {
  let qs = b.operand(source)
  b.budget.reserve(qs.width(), source.span.source_range())
  for lane in 0..<qs.width() {
    b.emit(
      Channel(@builder.reset_qubit),
      [@builder.qubit_id(qs.wire(lane))],
      source.span,
    )
  }
}

///|
fn Builder::emit(
  b : Builder,
  op : @circuit.Operation[@circuit.Qubit],
  qubits : Array[@circuit.Qubit],
  span : Span,
) -> Unit raise BuildError {
  let instruction = @circuit.Instruction::new(op, qubits) catch {
    e => raise span.build_error(@debug.to_string(e))
  }
  b.ops.push(instruction)
}

///|
fn Builder::integer(
  b : Builder,
  expr : Spanned[Expr],
  constant~ : Bool = false,
) -> Int32 raise BuildError {
  let n = b.numeric_expr(expr, 0, constant~).eval([])
  guard n.integer && n.value is Constant(value) else {
    raise expr.span.build_error("expected a constant integer")
  }
  value.to_int()
}

///|
#inline
fn arithmetic_op(
  op : Spanned[BinaryOp],
) -> @builder.ArithmeticOp raise BuildError {
  match op.value {
    Add => Add
    Sub => Sub
    Mul => Mul
    Div => Div
    Mod => Mod
    Pow => Pow
    _ => raise op.span.build_error("unsupported arithmetic operator")
  }
}

///|
fn Builder::numeric_expr(
  b : Builder,
  expr : Spanned[Expr],
  depth : Int32,
  constant~ : Bool = false,
) -> NumericExpr raise BuildError {
  guard depth < 256 else {
    raise expr.span.build_error("numeric expression is too deeply nested")
  }
  match expr.value {
    Literal(Timing(text)) => {
      let span = expr.span.source_range()
      Time(@builder.duration_literal(text, span), span)
    }
    Literal(Integer(text)) =>
      Fixed(@builder.integer_literal(text, expr.span.source_range()))
    Literal(Float(text)) =>
      Fixed(@builder.float_literal(text, expr.span.source_range()))
    Identifier(name) => {
      let key = name.to_owned()
      if @builder.math_constant(name) is Some(value) {
        return Fixed({
          value: @circuit.ParamExpr::constant(value),
          integer: false,
        })
      }
      match b.symbols.resolve(key) {
        Some(Formal(Angle(i))) => Parameter(i, expr.span.source_range())
        Some(Formal(Qubit(_))) =>
          raise expr.span.build_error("qubit used as a numeric parameter")
        Some(Const(Constant(n))) | Some(Decl(Constant(n))) => Fixed(n)
        Some(Const(Duration(value))) | Some(Decl(Duration(value))) =>
          Time(value, expr.span.source_range())
        Some(Index(_)) if constant =>
          raise expr.span.build_error(
            "loop variable '\{key}' is not a constant",
          )
        Some(Index(index)) =>
          Fixed({
            value: @circuit.ParamExpr::constant(index().to_double()),
            integer: true,
          })
        _ => raise expr.span.build_error("unknown numeric parameter '\{key}'")
      }
    }
    Call(name, args) => {
      guard @builder.math_function(name.value) is Some(f) && args.value is [arg] else {
        raise expr.span.build_error(
          "expected a supported one-argument math function",
        )
      }
      Function(
        expr.span.source_range(),
        f,
        b.numeric_expr(arg, depth + 1, constant~),
      )
    }
    Group(e) => b.numeric_expr(e, depth + 1, constant~)
    Unary({ value: Neg, .. }, { value: Literal(Integer(text)), .. }) =>
      Fixed(
        @builder.integer_literal(text, expr.span.source_range(), negative=true),
      )
    Unary({ value: Neg, .. }, e) =>
      b.numeric_expr(e, depth + 1, constant~).negative(expr.span.source_range())
    Binary(op, left, right) => {
      let operator = arithmetic_op(op)
      let a = b.numeric_expr(left, depth + 1, constant~)
      let z = b.numeric_expr(right, depth + 1, constant~)
      a.binary(operator, z, op.span.source_range())
    }
    _ => raise expr.span.build_error("unsupported numeric expression")
  }
}

///|
fn Builder::constant_binding(
  b : Builder,
  ty : Spanned[Type],
  initializer : Spanned[Initializer]?,
) -> Binding raise BuildError {
  guard initializer is Some(init) &&
    init.value is Value({ value: Expression(expr), .. }) else {
    raise ty.span.build_error("expected a constant initializer")
  }
  let target = b.resolve_type(ty)
  let value = b.numeric_expr(expr, 0)
  if target is Duration {
    guard value is Time(t, _) else {
      raise expr.span.build_error("expected a duration")
    }
    return Duration(t)
  }
  let n = value.eval([])
  guard n.value is Constant(number) else {
    raise init.span.build_error("expected a constant value")
  }
  let value = match target {
    Int(_) | UInt(_) if n.integer => {
      guard target.fits_integer(number.to_int()) else {
        raise expr.span.build_error("constant does not fit its integer type")
      }
      n
    }
    Float(None) | Float(Some(64)) => { ..n, integer: false, }
    Float(Some(32)) => {
      let rounded = Float::from_double(number).to_double()
      guard rounded.is_finite() else {
        raise expr.span.build_error("constant exceeds float[32] range")
      }
      { value: @circuit.ParamExpr::constant(rounded), integer: false, }
    }
    _ => raise ty.span.build_error("unsupported constant type or initializer")
  }
  Constant(value)
}

///|
fn Builder::modifiers(
  b : Builder,
  call : GateApplication,
) -> Modifiers raise BuildError {
  let controls = []
  let mut inverse = false
  let mut repetitions = 1
  for m in call.modifiers {
    match m.value {
      Inverse => inverse = !inverse
      Control(n) | NegativeControl(n) => {
        let width = n.map(e => b.integer(e)).unwrap_or(1)
        guard width > 0 && width <= call.operands.length() - controls.length() else {
          raise m.span.build_error("invalid number of control operands")
        }
        let bit = if m.value is Control(_) { 1U } else { 0U }
        for _ in 0..<width {
          controls.push(bit)
        }
      }
      Power(expr) => {
        let n = b.integer(expr)
        let count = n.to_int64().abs() * repetitions.to_int64()
        guard count <= 2147483647L else {
          raise m.span.build_error("gate power is too large")
        }
        repetitions = count.to_int()
        if n < 0 {
          inverse = !inverse
        }
      }
    }
  }
  { inverse, controls, repetitions, }
}

///|
fn Builder::resolve_call(
  b : Builder,
  call : GateApplication,
) -> ResolvedCall raise BuildError {
  if call.duration is Some(d) {
    raise d.span.build_error("gate durations are unsupported")
  }
  let name = call.name.value.to_owned()
  guard b.symbols.resolve(name) is Some(Decl(Gate(gate))) else {
    raise call.name.span.build_error("unknown gate '\{name}'")
  }
  let args = call.arguments.map(a => a.value).unwrap_or([])
  guard args.length() == gate.params else {
    raise call.name.span.build_error(
      "gate '\{name}' expects \{gate.params} parameters",
    )
  }
  let modifiers = b.modifiers(call)
  let arity = gate.qubits + modifiers.controls.length()
  guard call.operands.length() == arity else {
    raise call.name.span.build_error(
      "gate '\{name}' expects \{arity} qubit operands",
    )
  }
  {
    name,
    gate,
    arguments: args.map(e => b.numeric_expr(e, 0)),
    modifiers,
    span: call.name.span.source_range(),
  }
}

///|
fn Builder::gate_body(
  b : Builder,
  def : GateDefinition,
) -> Array[@builder.BodyCall] raise BuildError {
  b.symbols.enter(Definition)
  defer b.symbols.leave()
  for i, name in def.parameters {
    b.symbols.bind(name, Formal(Angle(i)))
  }
  for i, name in def.qubits {
    let wire : Register = {
      name: name.value.to_owned(),
      kind: Quantum,
      base: i,
      size: 1,
      scalar: true,
    }
    b.symbols.bind(name, Formal(Qubit(Single(wire, 0))))
  }
  let body : Array[@builder.BodyCall] = []
  for stmt in def.body.value {
    match stmt.value {
      GateCall(app) => {
        let call = b.resolve_call(app)
        let operands = app.operands.map(o => b.operand(o))
        let lanes = @builder.broadcast_width(operands, call.span)
        for lane in 0..<lanes {
          let ids = operands.map(o => o.wire(lane))
          @builder.distinct(ids, call.span)
          body.push(Apply(call, ids))
        }
      }
      Alias(name, parts) =>
        b.symbols.bind(name, Formal(Qubit(b.resolve_alias(name, parts))))
      Barrier(operands) => {
        let wires = b.directive_wires(operands, def.qubits.length())
        if !wires.is_empty() {
          body.push(Directive(Barrier, wires, stmt.span.source_range()))
        }
      }
      Delay(expr, operands) => {
        let wires = b.directive_wires(
          operands,
          def.qubits.length(),
          reject_duplicates=true,
        )
        body.push(
          Directive(Delay(b.duration(expr)), wires, stmt.span.source_range()),
        )
      }
      _ =>
        raise stmt.span.build_error(
          "expected a gate call, alias, delay or barrier in a gate body",
        )
    }
  }
  body
}

///|
fn Builder::define_gate(
  b : Builder,
  def : GateDefinition,
) -> Unit raise BuildError {
  let body = b.gate_body(def)
  b.symbols.bind(
    def.name,
    Decl(
      Gate({
        params: def.parameters.length(),
        qubits: def.qubits.length(),
        body: Defined(body),
      }),
    ),
  )
}

///|
fn Builder::apply(b : Builder, app : GateApplication) -> Unit raise BuildError {
  let call = b.resolve_call(app)
  let operands = app.operands.map(o => b.operand(o))
  let lanes = @builder.broadcast_width(operands, call.span)
  // Expand once, then reuse the same gates across all register lanes.
  let steps = call.expand(lanes, b.budget)
  for lane in 0..<lanes {
    let ids = operands.map(o => o.wire(lane))
    @builder.distinct(ids, call.span)
    for step in steps {
      b.emit_step(step, ids, app.name.span)
    }
  }
}

///|
fn Builder::emit_step(
  b : Builder,
  step : GateStep,
  ids : Array[Int32],
  span : Span,
) -> Unit raise BuildError {
  let op : @circuit.Operation[@circuit.Qubit] = match step.op {
    Phase(p) => return b.add_phase(p, span)
    PhasedU(g, p) => {
      b.add_phase(@circuit.ParamExpr::constant(p), span)
      Gate(@gate.Gate::standard(g))
    }
    Barrier => Barrier
    Delay(duration) => Delay(duration)
    Unitary(g) => Gate(g)
  }
  b.emit(op, step.operands.map(i => @builder.qubit_id(ids[i])), span)
}

///|
fn Builder::add_phase(
  b : Builder,
  angle : @circuit.ParamExpr,
  span : Span,
) -> Unit raise BuildError {
  if angle.constant_value() == Some(0.0) {
    return
  }
  // A phase following a possible jump must stay at its original position.
  if b.symbols.scope.in_loop() && b.ops.iter().any(i => i.jumps()) {
    let phase = @circuit.GlobalPhase::instruction(angle) catch {
      e => raise span.build_error(@debug.to_string(e))
    }
    if phase is Some(op) {
      b.ops.push(op)
    }
    return
  }
  let last = b.phases.length() - 1
  if last >= 0 && b.phases[last] is Constant(x) && angle is Constant(y) {
    guard (x + y).is_finite() else {
      raise span.build_error("global phase overflow")
    }
    b.phases[last] = @circuit.ParamExpr::constant(x + y)
  } else {
    b.phases.push(angle)
  }
}

///|
/// Pair terms so a long sequence of phases has logarithmic expression depth.
fn phase_sum(terms : ArrayView[@circuit.ParamExpr]) -> @circuit.ParamExpr {
  match terms.length() {
    0 => @circuit.ParamExpr::constant(0)
    1 => terms[0]
    n => phase_sum(terms[:n / 2]) + phase_sum(terms[n / 2:])
  }
}

///|
fn Builder::predicate(
  b : Builder,
  expr : Spanned[Expr],
  depth : Int32,
) -> &@circuit.Condition raise BuildError {
  guard depth < 256 else {
    raise expr.span.build_error("condition is too deeply nested")
  }

  match expr.value {
    Group(inner) => b.predicate(inner, depth + 1)
    Unary({ value: LogicalNot, .. }, x) =>
      @circuit.MeasurementCondition::Not(b.predicate(x, depth + 1))
    Binary({ value: LogicalAnd, .. }, l, r) =>
      @circuit.MeasurementCondition::And(
        b.predicate(l, depth + 1),
        b.predicate(r, depth + 1),
      )
    Binary({ value: LogicalOr, .. }, l, r) =>
      @circuit.MeasurementCondition::Or(
        b.predicate(l, depth + 1),
        b.predicate(r, depth + 1),
      )
    Binary(op, l, r) if op.value is (Equal | NotEqual) => {
      let bits = b.select(wire_ref(l), Classical)
      let value = b.integer(r)
      guard value >= 0 else {
        raise r.span.build_error("expected a nonnegative bit value")
      }
      let condition : &@circuit.Condition = BitTest::{
        bits,
        expected: Some(value),
      }
      if op.value is Equal {
        condition
      } else {
        @circuit.MeasurementCondition::Not(condition)
      }
    }
    _ => BitTest::{ bits: b.select(wire_ref(expr), Classical), expected: None, }
  }
}

///|
fn Builder::scope_body(
  b : Builder,
  body : Spanned[Array[Spanned[Stmt]]],
) -> @circuit.Circuit[@circuit.Qubit] raise BuildError {
  b.block_body(Some({ value: Scope(body.value), span: body.span, }))
}

///|
fn Builder::block_body(
  b : Builder,
  stmt : Spanned[Stmt]?,
  kind~ : ScopeKind = Block,
) -> @circuit.Circuit[@circuit.Qubit] raise BuildError {
  guard stmt is Some(s) else { return try! @circuit.Circuit::new([]) }
  let sub = { ..b, ops: [], phases: [], }
  sub.block(s, kind~)
  sub.finish_block(s.span)
}

///|
fn Builder::finish_block(
  b : Builder,
  span : Span,
) -> @circuit.Circuit[@circuit.Qubit] raise BuildError {
  try {
    let circuit = @circuit.Circuit::from_op(b.ops)
    circuit.set_global_phase(phase_sum(b.phases[:]))
    circuit
  } catch {
    e => raise span.build_error(@debug.to_string(e))
  }
}

///|
fn Builder::branch(
  b : Builder,
  cond : Spanned[Expr],
  yes : Spanned[Stmt],
  no : Spanned[Stmt]?,
) -> Unit raise BuildError {
  // Integer loop indices are known when each iteration is built.
  if cond.value is Binary(op, left, right) &&
    left.value is Identifier(name) &&
    b.symbols.resolve(name.to_owned()) is Some(Index(_)) {
    let a = b.integer(left)
    let z = b.integer(right)
    let take = match op.value {
      Equal => a == z
      NotEqual => a != z
      Less => a < z
      Greater => a > z
      LessEqual => a <= z
      GreaterEqual => a >= z
      _ => raise op.span.build_error("expected an integer comparison")
    }
    if take {
      b.block(yes)
    } else if no is Some(other) {
      b.block(other)
    }
    return
  }
  b.budget.reserve(1, cond.span.source_range())
  let condition = b.predicate(cond, 0)
  let on_true = b.block_body(Some(yes))
  let on_false = b.block_body(no)
  b.append_block(cond.span, c => c.if_else(condition, on_true, on_false))
}

///|
fn Builder::switch_target(
  b : Builder,
  expr : Spanned[Expr],
) -> @circuit.IntExpr raise BuildError {
  match expr.value {
    Group(inner) => b.switch_target(inner)
    Cast(ty, arg) => {
      let target = b.resolve_type(ty)
      guard target is (Int(size) | UInt(size)) else {
        raise ty.span.build_error("expected an integer switch target")
      }
      let bits = b.select(wire_ref(arg), Classical)
      // An unsized switch selector already uses the circuit's Int32 conversion.
      if size is Some(_) && !bit_type(bits).can_cast_to(target) {
        raise ty.span.build_error("integer width must match the selected bits")
      }
      let signed = target is Int(_) && (size is Some(_) || bits.width() == 32)
      guard bits.width() <= (if signed { 32 } else { 31 }) else {
        raise arg.span.build_error("switch target exceeds Int32")
      }
      let inputs = ReadOnlyArray::makei(bits.width(), i => {
        (@builder.clbit_id(bits.wire(i)), bits.key(i))
      })
      Bits(inputs, signed~)
    }
    _ => Constant(b.integer(expr))
  }
}

///|
fn Builder::switch(
  b : Builder,
  cond : Spanned[Expr],
  arms : Array[Spanned[SwitchArm]],
) -> Unit raise BuildError {
  b.budget.reserve(1, cond.span.source_range())
  let target = b.switch_target(cond)
  let cases = []
  let mut default = None
  for arm in arms {
    guard default is None else {
      raise arm.span.build_error("default must appear once and last")
    }
    match arm.value {
      Case(values, body) => {
        let labels = values.map(v => b.integer(v, constant=true))
        cases.push((labels, b.scope_body(body)))
      }
      Default(body) => default = Some(b.scope_body(body))
    }
  }
  b.append_block(cond.span, c => c.switch(target, cases, default?))
}

///|
const MAX_ITERATIONS = 1024

///|
fn Builder::while_loop(
  b : Builder,
  cond : Spanned[Expr],
  body : Spanned[Stmt],
) -> Unit raise BuildError {
  b.budget.reserve(1, cond.span.source_range())
  let condition = b.predicate(cond, 0)
  let circuit = b.block_body(Some(body), kind=Loop)
  b.append_block(cond.span, c => {
    c.while_loop(condition, circuit, max_iterations=MAX_ITERATIONS)
  })
}

///|
/// Ranges include both endpoints. Keep the arithmetic wide until the count
/// fits in the circuit, without allocating an array for the range.
fn Builder::loop_values(
  b : Builder,
  domain : Spanned[Iteration],
  ty : @semantic.Type,
) -> (Int32, (Int32) -> Int32) raise BuildError {
  match domain.value {
    Set(items) => {
      let values = items.map(e => b.integer(e))
      guard values.iter().all(n => ty.fits_integer(n)) else {
        raise domain.span.build_error(
          "value does not fit the loop variable type",
        )
      }
      (values.length(), i => values[i])
    }
    Range(bounds) => {
      guard bounds.value.start is Some(a) && bounds.value.stop is Some(z) else {
        raise bounds.span.build_error("expected both loop bounds")
      }
      let start = b.integer(a).to_int64()
      let stop = b.integer(z).to_int64()
      let step = bounds.value.step
        .map(e => b.integer(e))
        .unwrap_or(1)
        .to_int64()
      guard step != 0 else { raise bounds.span.build_error("zero loop step") }
      let count = if (step > 0 && start > stop) || (step < 0 && start < stop) {
        0L
      } else {
        (stop - start) / step + 1L
      }
      guard count <= 2147483647L else {
        raise bounds.span.build_error("loop count exceeds Int32")
      }
      fn value(i : Int32) -> Int32 {
        (start + step * i.to_int64()).to_int()
      }
      let n = count.to_int()
      if n > 0 && (!ty.fits_integer(value(0)) || !ty.fits_integer(value(n - 1))) {
        raise domain.span.build_error(
          "value does not fit the loop variable type",
        )
      }
      (n, value)
    }
    Expression(_) =>
      raise domain.span.build_error("expected an integer range or set")
  }
}

///|
fn Builder::for_loop(
  b : Builder,
  ty : Spanned[Type],
  name : Spanned[StringView],
  domain : Spanned[Iteration],
  body : Spanned[Stmt],
) -> Unit raise BuildError {
  let index_type = b.resolve_type(ty)
  guard index_type is (Int(_) | UInt(_)) else {
    raise ty.span.build_error("expected int or uint loop variable")
  }
  let (count, value) = b.loop_values(domain, index_type)
  b.budget.reserve(1, domain.span.source_range())
  if count == 0 {
    return
  }
  // Build the first iteration once. A read in any nested block also counts.
  let mut used = false
  fn iteration(current : Int32) -> Builder raise BuildError {
    b.symbols.enter(Loop)
    defer b.symbols.leave()
    b.symbols.bind(
      name,
      Index(() => {
        used = true
        current
      }),
    )
    let sub = { ..b, ops: [], phases: [], }
    sub.block_contents(body)
    sub
  }
  let first = iteration(value(0))
  if !used {
    let circuit = first.finish_block(body.span)
    b.append_block(domain.span, c => c.for_loop(count, circuit))
    return
  }
  b.budget.reserve(count, domain.span.source_range())
  let iterations = [first]
  for i in 1..<count {
    iterations.push(iteration(value(i)))
  }
  if iterations.iter().any(it => it.ops.iter().any(op => op.jumps())) {
    let bodies = iterations.map(it => it.finish_block(body.span))
    b.append_block(domain.span, c => c.for_each(bodies))
  } else {
    for it in iterations {
      b.add_phase(phase_sum(it.phases[:]), body.span)
      b.ops.push_iter(it.ops.iter())
    }
  }
}

///|
fn Builder::append_block(
  b : Builder,
  span : Span,
  append : (@circuit.Circuit[@circuit.Qubit]) -> Unit raise @circuit.CircuitError,
) -> Unit raise BuildError {
  let wrapper = try! @circuit.Circuit::new([])
  append(wrapper) catch {
    e => raise span.build_error(@debug.to_string(e))
  }
  b.ops.push_iter(wrapper.instructions())
}

///|
fn Builder::block_contents(
  b : Builder,
  body : Spanned[Stmt],
) -> Unit raise BuildError {
  if body.value is Scope(stmts) {
    for stmt in stmts {
      b.statement(stmt)
    }
  } else {
    b.statement(body)
  }
}

///|
fn Builder::block(
  b : Builder,
  body : Spanned[Stmt],
  kind~ : ScopeKind = Block,
) -> Unit raise BuildError {
  b.symbols.enter(kind)
  defer b.symbols.leave()
  b.block_contents(body)
}

///|
fn wire_ref(expr : Spanned[Expr]) -> LValue raise BuildError {
  let indices = []
  let mut base = expr
  for ;; {
    match base.value {
      Group(inner) => base = inner
      Index(inner, idx) => {
        indices.push(idx)
        base = inner
      }
      Identifier(value) =>
        return { name: { value, span: base.span, }, indices: indices.rev(), }
      _ => raise base.span.build_error("expected a declared wire or register")
    }
  }
}

///|
fn Builder::resolve_alias(
  b : Builder,
  name : Spanned[StringView],
  parts : Array[Spanned[Expr]],
) -> Selection raise BuildError {
  guard !parts.is_empty() else { raise name.span.build_error("empty alias") }
  fn resolve(part : Spanned[Expr]) -> Selection raise BuildError {
    match part.value {
      Group(inner) => resolve(inner)
      HardwareQubit(text) =>
        b.operand({ value: Hardware(text), span: part.span, })
      _ => b.resolve_wires(wire_ref(part))
    }
  }
  if parts is [part] {
    return resolve(part)
  }
  let mut kind : WireKind? = None
  let seen = Map([])
  let items = []
  for part in parts {
    let selected = resolve(part)
    let current = selected.kind()
    guard kind is None || kind == Some(current) else {
      raise part.span.build_error(
        "cannot concatenate qubits and classical bits",
      )
    }
    kind = Some(current)
    for lane in 0..<selected.width() {
      let id = selected.wire(lane)
      guard !seen.contains(id) else {
        raise part.span.build_error("duplicate wire in alias")
      }
      seen[id] = ()
      items.push(selected.at(lane))
    }
  }
  View(ReadOnlyArray::from_array(items))
}

///|
fn Builder::resolve_wires(
  b : Builder,
  ref_ : LValue,
) -> Selection raise BuildError {
  let key = ref_.name.value.to_owned()
  let mut selected : Selection = match b.symbols.resolve(key) {
    Some(Formal(Qubit(q))) => q
    Some(Decl(Wires(r))) => if r.scalar { Single(r, 0) } else { Whole(r) }
    Some(Decl(Alias(a))) => a
    _ if b.symbols.scope.kind is Definition =>
      raise ref_.name.span.build_error(
        "expected a qubit parameter of this gate",
      )
    _ => raise ref_.name.span.build_error("unknown wire '\{key}'")
  }
  for idx in ref_.indices {
    selected = b.slice(selected, idx)
  }
  selected
}

///|
fn Builder::select(
  b : Builder,
  ref_ : LValue,
  kind : WireKind,
) -> Selection raise BuildError {
  let selected = b.resolve_wires(ref_)
  guard selected.kind() == kind else {
    let expected = if kind == Quantum { "qubit" } else { "bit" }
    raise ref_.name.span.build_error(
      "expected a \{expected} operand, found '\{ref_.name.value}'",
    )
  }
  selected
}

///|
fn Builder::operand(
  b : Builder,
  operand : Spanned[Operand],
) -> Selection raise BuildError {
  match operand.value {
    Register(r) => b.select(r, Quantum)
    Hardware(text) => {
      guard !(b.symbols.scope.kind is Definition) else {
        raise operand.span.build_error(
          "expected a qubit parameter of this gate",
        )
      }
      b.hardware_qubit(text, operand.span)
    }
  }
}

///|
fn Builder::directive_wires(
  b : Builder,
  operands : Array[Spanned[Operand]],
  count : Int32,
  reject_duplicates~ : Bool = false,
) -> Array[Int32] raise BuildError {
  if operands.is_empty() {
    return Array::makei(count, i => i)
  }
  let wires = Map([])
  for operand in operands {
    let selected = b.operand(operand)
    for lane in 0..<selected.width() {
      let wire = selected.wire(lane)
      if reject_duplicates && wires.contains(wire) {
        raise operand.span.build_error(
          "delay operands must refer to distinct qubits",
        )
      }
      wires[wire] = ()
    }
  }
  wires.keys().collect()
}

///|
fn Builder::slice(
  b : Builder,
  source : Selection,
  idx : Spanned[IndexList],
) -> Selection raise BuildError {
  guard !(source is Single(_, _)) else {
    raise idx.span.build_error("cannot index a scalar wire")
  }
  let n = source.width()
  fn index(e : Spanned[Expr]) -> Int32 raise BuildError {
    let i = b.integer(e)
    guard i >= -n && i < n else {
      raise e.span.build_error("wire index out of bounds")
    }
    if i < 0 {
      n + i
    } else {
      i
    }
  }
  match idx.value {
    Items([Single(e)]) => {
      let (r, i) = source.at(index(e))
      Single(r, i)
    }
    Set(es) => {
      let seen = Map([])
      for e in es {
        let i = index(e)
        guard !seen.contains(i) else {
          raise e.span.build_error("duplicate wire index")
        }
        seen[i] = ()
      }
      guard !seen.is_empty() else {
        raise idx.span.build_error("empty wire selection")
      }
      View(
        ReadOnlyArray::from_array(seen.keys().map(i => source.at(i)).collect()),
      )
    }
    Items([Range({ value: bounds, .. })]) => {
      let step = bounds.step.map(e => b.integer(e)).unwrap_or(1)
      guard step != 0 else { raise idx.span.build_error("zero slice step") }
      let start = bounds.start
        .map(index)
        .unwrap_or(if step > 0 { 0 } else { n - 1 })
      let stop = bounds.stop
        .map(index)
        .unwrap_or(if step > 0 { n - 1 } else { 0 })
      guard (step > 0 && start <= stop) || (step < 0 && start >= stop) else {
        raise idx.span.build_error("empty wire selection")
      }
      if start == 0 && stop == n - 1 && step == 1 {
        return source
      }
      let count = (stop - start) / step + 1
      View(ReadOnlyArray::makei(count, i => source.at(start + i * step)))
    }
    _ => raise idx.span.build_error("expected a one-dimensional wire selection")
  }
}
