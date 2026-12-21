///|
using @builder {
  type Register,
  type CircuitGate,
  type NumberValue,
  type BitTest,
  type BuildError,
  type GateFormal,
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
  in_loop : Bool
  // Active loop variables.
  indices : Map[String, () -> Int32]
  symbols : Map[String, Binding]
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
    in_loop: false,
    indices: {},
    symbols: {},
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
  // Add builtin gates.
  for (name, gate) in @builder.builtin_gates {
    b.symbols[name] = Gate(gate)
  }
  for stmt in program.statements {
    b.statement(stmt)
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
  for _, binding in self.symbols {
    if binding is Wires(r) && r.kind == kind && !r.scalar {
      data = data.add(
        r.name,
        ReadOnlyArray::from_array(wires[r.base:r.base + r.size]),
      )
    }
  }
  data
}

///|
fn Builder::declare_symbol(
  self : Builder,
  name : Spanned[StringView],
  value : Binding,
) -> Unit raise BuildError {
  let key = name.value.to_owned()
  guard !self.symbols.contains(key) &&
    @builder.math_constant(name.value) is None else {
    raise name.span.build_error("'\{key}' is already declared")
  }
  self.symbols[key] = value
}

///|
fn Builder::statement(
  b : Builder,
  stmt : Spanned[Stmt],
) -> Unit raise BuildError {
  match stmt.value {
    Include(path) => {
      guard path.value is ("\"stdgates.inc\"" | "'stdgates.inc'") else {
        raise path.span.build_error("unsupported include \{path.value}")
      }
      for (name, gate) in @builder.standard_gates {
        b.declare_symbol({ value: name[:], span: path.span, }, Gate(gate))
      }
    }
    QuantumDecl(ty, name) | LegacyDecl(ty, name) => ignore(b.register(ty, name))
    ClassicalDecl(ty, name, init) if ty.value is Duration =>
      b.declare_symbol(name, b.constant_binding(ty, init))
    ClassicalDecl(ty, name, init) => {
      let target = b.register(ty, name)
      if init is Some(i) {
        guard i.value is Value({ value: Measure(source), .. }) else {
          raise i.span.build_error("expected a measurement initializer")
        }
        b.measure(source, Some(target))
      }
    }
    Input(ty, name) => {
      guard ty.value is (Float(width) | Angle(width)) else {
        raise ty.span.build_error("expected a float or angle input")
      }
      if width is Some(w) && b.integer(w) <= 0 {
        raise w.span.build_error("expected a positive input width")
      }
      let param = @circuit.Parameter::new(name.value.to_owned())
      b.declare_symbol(name, Constant({ value: param.expr(), integer: false, }))
    }
    Constant(ty, name, init) =>
      b.declare_symbol(name, b.constant_binding(ty, Some(init)))
    Alias(name, parts) =>
      b.declare_symbol(name, Alias(b.resolve_alias(name, parts)))
    GateDef(def) => b.define_gate(def)
    _ => b.operation(stmt)
  }
}

///|
fn Builder::operation(
  b : Builder,
  stmt : Spanned[Stmt],
) -> Unit raise BuildError {
  match stmt.value {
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
    Scope(stmts) => b.scope(stmts)
    Box(width, body) => {
      let duration = width.map(expr => b.duration(expr))
      b.budget.reserve(1, stmt.span.source_range())
      let circuit = b.scope_body(body)
      b.append_block(stmt.span, c => c.box(circuit, duration?))
    }
    // An unbraced branch or loop can consist of just one alias declaration.
    Alias(name, parts) => ignore(b.resolve_alias(name, parts))
    Break | Continue => {
      guard b.in_loop else {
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
  formals~ : Map[String, GateFormal] = {},
) -> @circuit.Duration raise BuildError {
  guard b.numeric_expr(expr, formals, 0) is Time(value, _) else {
    raise expr.span.build_error("expected a duration")
  }
  value.duration(expr.span.source_range())
}

///|
fn Builder::register(
  b : Builder,
  ty : Spanned[Type],
  name : Spanned[StringView],
) -> Selection raise BuildError {
  let (kind, width) : (WireKind, Spanned[Expr]?) = match ty.value {
    Qubit(w) | QReg(w) => (Quantum, w)
    Bit(w) | CReg(w) => (Classical, w)
    _ => raise ty.span.build_error("expected a qubit or bit declaration")
  }
  let size = width.map(w => b.integer(w)).unwrap_or(1)
  guard size > 0 && size <= b.max_wires - b.qubit_count() - b.nc else {
    raise ty.span.build_error("invalid register size or wire limit exceeded")
  }
  let base = if kind == Quantum { b.qubit_count() } else { b.nc }
  let r : @builder.Register = {
    kind,
    base,
    size,
    name: name.value.to_owned(),
    scalar: width is None,
  }
  b.declare_symbol(name, Wires(r))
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
fn Builder::measure(
  b : Builder,
  source : Spanned[Operand],
  target : Selection?,
) -> Unit raise BuildError {
  let qs = b.operand(source)
  let width = qs.width()
  if target is Some(t) && t.width() != width {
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
  formals~ : Map[String, GateFormal] = {},
) -> Int32 raise BuildError {
  let n = b.numeric_expr(expr, formals, 0).eval([])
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
  formals : Map[String, GateFormal],
  depth : Int32,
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
      match formals.get(key) {
        Some(Angle(i)) => Parameter(i, expr.span.source_range())
        Some(Qubit(_)) =>
          raise expr.span.build_error("qubit used as a numeric parameter")
        None =>
          if @builder.math_constant(name) is Some(value) {
            Fixed({
              value: @circuit.ParamExpr::constant(value),
              integer: false,
            })
          } else if b.symbols.get(key) is Some(Constant(n)) {
            Fixed(n)
          } else if b.symbols.get(key) is Some(Duration(value)) {
            Time(value, expr.span.source_range())
          } else if b.indices.get(key) is Some(index) {
            Fixed({
              value: @circuit.ParamExpr::constant(index().to_double()),
              integer: true,
            })
          } else {
            raise expr.span.build_error("unknown numeric parameter '\{key}'")
          }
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
        b.numeric_expr(arg, formals, depth + 1),
      )
    }
    Group(e) => b.numeric_expr(e, formals, depth + 1)
    Unary({ value: Neg, .. }, { value: Literal(Integer(text)), .. }) =>
      Fixed(
        @builder.integer_literal(text, expr.span.source_range(), negative=true),
      )
    Unary({ value: Neg, .. }, e) =>
      b.numeric_expr(e, formals, depth + 1).negative(expr.span.source_range())
    Binary(op, left, right) => {
      let operator = arithmetic_op(op)
      let a = b.numeric_expr(left, formals, depth + 1)
      let z = b.numeric_expr(right, formals, depth + 1)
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
  let value = b.numeric_expr(expr, {}, 0)
  if ty.value is Duration {
    guard value is Time(t, _) else {
      raise expr.span.build_error("expected a duration")
    }
    return Duration(t)
  }
  let n = value.eval([])
  guard n.value is Constant(number) else {
    raise init.span.build_error("expected a constant value")
  }
  let value = match ty.value {
    Int(None) if n.integer => n
    UInt(None) if n.integer && number >= 0 => n
    Float(None) => { ..n, integer: false, }
    _ =>
      raise ty.span.build_error(
        "expected an unsized int, uint or float constant with a matching value",
      )
  }
  Constant(value)
}

///|
fn Builder::modifiers(
  b : Builder,
  call : GateApplication,
  formals : Map[String, GateFormal],
) -> Modifiers raise BuildError {
  let controls = []
  let mut inverse = false
  let mut repetitions = 1
  for m in call.modifiers {
    match m.value {
      Inverse => inverse = !inverse
      Control(n) | NegativeControl(n) => {
        let width = n.map(e => b.integer(e, formals~)).unwrap_or(1)
        guard width > 0 && width <= call.operands.length() - controls.length() else {
          raise m.span.build_error("invalid number of control operands")
        }
        let bit = if m.value is Control(_) { 1U } else { 0U }
        for _ in 0..<width {
          controls.push(bit)
        }
      }
      Power(expr) => {
        let n = b.integer(expr, formals~)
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
  formals : Map[String, GateFormal],
) -> ResolvedCall raise BuildError {
  if call.duration is Some(d) {
    raise d.span.build_error("gate durations are unsupported")
  }
  let name = call.name.value.to_owned()
  guard !formals.contains(name) && b.symbols.get(name) is Some(Gate(gate)) else {
    raise call.name.span.build_error("unknown gate '\{name}'")
  }
  let args = call.arguments.map(a => a.value).unwrap_or([])
  guard args.length() == gate.params else {
    raise call.name.span.build_error(
      "gate '\{name}' expects \{gate.params} parameters",
    )
  }
  let modifiers = b.modifiers(call, formals)
  let arity = gate.qubits + modifiers.controls.length()
  guard call.operands.length() == arity else {
    raise call.name.span.build_error(
      "gate '\{name}' expects \{arity} qubit operands",
    )
  }
  {
    name,
    gate,
    arguments: args.map(e => b.numeric_expr(e, formals, 0)),
    modifiers,
    span: call.name.span.source_range(),
  }
}

///|
fn formal_names(
  names : Array[Spanned[StringView]],
  formals : Map[String, GateFormal],
  kind : (Int32) -> GateFormal,
) -> Unit raise BuildError {
  for i, name in names {
    let key = name.value.to_owned()
    guard !formals.contains(key) && @builder.math_constant(name.value) is None else {
      raise name.span.build_error(
        "duplicate or reserved gate parameter '\{key}'",
      )
    }
    formals[key] = kind(i)
  }
}

///|
fn Builder::define_gate(
  b : Builder,
  def : GateDefinition,
) -> Unit raise BuildError {
  let formals = Map([])
  formal_names(def.parameters, formals, i => Angle(i))
  formal_names(def.qubits, formals, i => {
    let wire : Register = {
      name: def.qubits[i].value.to_owned(),
      kind: Quantum,
      base: i,
      size: 1,
      scalar: true,
    }
    Qubit(Single(wire, 0))
  })
  let body : Array[@builder.BodyCall] = []
  for stmt in def.body.value {
    match stmt.value {
      GateCall(app) => {
        let call = b.resolve_call(app, formals)
        let operands = app.operands.map(o => b.operand(o, formals~))
        let lanes = @builder.broadcast_width(operands, call.span)
        for lane in 0..<lanes {
          let ids = operands.map(o => o.wire(lane))
          @builder.distinct(ids, call.span)
          body.push(Apply(call, ids))
        }
      }
      Alias(name, parts) => {
        let key = name.value.to_owned()
        guard !formals.contains(key) &&
          @builder.math_constant(name.value) is None else {
          raise name.span.build_error(
            "duplicate or reserved gate parameter '\{key}'",
          )
        }
        formals[key] = Qubit(b.resolve_alias(name, parts, formals~))
      }
      Barrier(operands) => {
        let wires = b.directive_wires(operands, def.qubits.length(), formals~)
        if !wires.is_empty() {
          body.push(Directive(Barrier, wires, stmt.span.source_range()))
        }
      }
      Delay(expr, operands) => {
        let wires = b.directive_wires(
          operands,
          def.qubits.length(),
          formals~,
          reject_duplicates=true,
        )
        body.push(
          Directive(
            Delay(b.duration(expr, formals~)),
            wires,
            stmt.span.source_range(),
          ),
        )
      }
      _ =>
        raise stmt.span.build_error(
          "expected a gate call, alias, delay or barrier in a gate body",
        )
    }
  }
  b.declare_symbol(
    def.name,
    Gate({
      params: def.parameters.length(),
      qubits: def.qubits.length(),
      body: Defined(body),
    }),
  )
}

///|
fn Builder::apply(b : Builder, app : GateApplication) -> Unit raise BuildError {
  let call = b.resolve_call(app, {})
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
  if b.in_loop && b.ops.iter().any(i => i.jumps()) {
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
) -> @circuit.Circuit[@circuit.Qubit] raise BuildError {
  guard stmt is Some(s) else { return try! @circuit.Circuit::new([]) }
  let sub = { ..b, ops: [], phases: [], }
  sub.operation(s)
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
    b.indices.contains(name.to_owned()) {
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
      b.operation(yes)
    } else if no is Some(other) {
      b.operation(other)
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
      let size = match ty.value {
        Int(size) | UInt(size) => size
        _ => raise ty.span.build_error("expected an integer switch target")
      }
      let bits = b.select(wire_ref(arg), Classical)
      if size is Some(n) && b.integer(n) != bits.width() {
        raise ty.span.build_error("integer width must match the selected bits")
      }
      let signed = ty.value is Int(_) && (size is Some(_) || bits.width() == 32)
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
  // Case labels must be constant even when the loop index is known.
  let constants = if b.indices.is_empty() { b } else { { ..b, indices: {}, } }
  let cases = []
  let mut default = None
  for arm in arms {
    guard default is None else {
      raise arm.span.build_error("default must appear once and last")
    }
    match arm.value {
      Case(values, body) => {
        let labels = values.map(v => constants.integer(v))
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
  let loop_builder = { ..b, in_loop: true, }
  let circuit = loop_builder.block_body(Some(body))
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
  unsigned : Bool,
) -> (Int32, (Int32) -> Int32) raise BuildError {
  match domain.value {
    Set(items) => {
      let values = items.map(e => b.integer(e))
      guard !unsigned || !values.iter().any(n => n < 0) else {
        raise domain.span.build_error("negative value for uint loop variable")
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
      if unsigned && n > 0 && (start < 0 || value(n - 1) < 0) {
        raise domain.span.build_error("negative value for uint loop variable")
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
  guard ty.value is (Int(None) | UInt(None)) else {
    raise ty.span.build_error("expected int or uint loop variable")
  }
  let (count, value) = b.loop_values(domain, ty.value is UInt(_))
  b.budget.reserve(1, domain.span.source_range())
  if count == 0 {
    return
  }
  let key = name.value.to_owned()
  guard !b.symbols.contains(key) &&
    !b.indices.contains(key) &&
    @builder.math_constant(name.value) is None else {
    raise name.span.build_error("loop variable is already declared")
  }
  // Build the first iteration once. A read in any nested block also counts.
  let mut used = false
  let mut current = value(0)
  b.indices[key] = () => {
    used = true
    current
  }
  defer b.indices.remove(key)
  let first = { ..b, in_loop: true, ops: [], phases: [], }
  first.operation(body)
  if !used {
    let circuit = first.finish_block(body.span)
    b.append_block(domain.span, c => c.for_loop(count, circuit))
    return
  }
  b.budget.reserve(count, domain.span.source_range())
  let iterations = [first]
  for i in 1..<count {
    current = value(i)
    let iteration = { ..first, ops: [], phases: [], }
    iteration.operation(body)
    iterations.push(iteration)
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
/// Restore names shadowed by local declarations when leaving the block.
fn Builder::scope(
  b : Builder,
  stmts : Array[Spanned[Stmt]],
) -> Unit raise BuildError {
  let previous = Map([])
  for stmt in stmts {
    let (name, binding) : (Spanned[StringView], Binding) = match stmt.value {
      Alias(name, parts) => (name, Alias(b.resolve_alias(name, parts)))
      ClassicalDecl(ty, name, init) if ty.value is Duration =>
        (name, b.constant_binding(ty, init))
      Constant(ty, name, init) => (name, b.constant_binding(ty, Some(init)))
      _ => {
        b.operation(stmt)
        continue
      }
    }
    let key = name.value.to_owned()
    guard !previous.contains(key) && @builder.math_constant(name.value) is None else {
      raise name.span.build_error("'\{key}' is already declared")
    }
    previous[key] = b.symbols.get(key)
    b.symbols[key] = binding
  }
  for key, old in previous {
    if old is Some(value) {
      b.symbols[key] = value
    } else {
      b.symbols.remove(key)
    }
  }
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
  formals~ : Map[String, GateFormal] = {},
) -> Selection raise BuildError {
  guard !parts.is_empty() else { raise name.span.build_error("empty alias") }
  fn resolve(part : Spanned[Expr]) -> Selection raise BuildError {
    match part.value {
      Group(inner) => resolve(inner)
      HardwareQubit(text) =>
        b.operand({ value: Hardware(text), span: part.span, }, formals~)
      _ => b.resolve_wires(wire_ref(part), formals)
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
  formals : Map[String, GateFormal],
) -> Selection raise BuildError {
  let key = ref_.name.value.to_owned()
  let mut selected : Selection = if !formals.is_empty() {
    guard formals.get(key) is Some(Qubit(q)) else {
      raise ref_.name.span.build_error(
        "expected a qubit parameter of this gate",
      )
    }
    q
  } else {
    match b.symbols.get(key) {
      Some(Wires(r)) => if r.scalar { Single(r, 0) } else { Whole(r) }
      Some(Alias(a)) => a
      _ => raise ref_.name.span.build_error("unknown wire '\{key}'")
    }
  }
  for idx in ref_.indices {
    selected = b.slice(selected, idx, formals)
  }
  selected
}

///|
fn Builder::select(
  b : Builder,
  ref_ : LValue,
  kind : WireKind,
  formals~ : Map[String, GateFormal] = {},
) -> Selection raise BuildError {
  let selected = b.resolve_wires(ref_, formals)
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
  formals~ : Map[String, GateFormal] = {},
) -> Selection raise BuildError {
  match operand.value {
    Register(r) => b.select(r, Quantum, formals~)
    Hardware(text) => {
      guard formals.is_empty() else {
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
  formals~ : Map[String, GateFormal] = {},
  reject_duplicates~ : Bool = false,
) -> Array[Int32] raise BuildError {
  if operands.is_empty() {
    return Array::makei(count, i => i)
  }
  let wires = Map([])
  for operand in operands {
    let selected = b.operand(operand, formals~)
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
  formals : Map[String, GateFormal],
) -> Selection raise BuildError {
  guard !(source is Single(_, _)) else {
    raise idx.span.build_error("cannot index a scalar wire")
  }
  let n = source.width()
  fn index(e : Spanned[Expr]) -> Int32 raise BuildError {
    let i = b.integer(e, formals~)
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
      let step = bounds.step.map(e => b.integer(e, formals~)).unwrap_or(1)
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
