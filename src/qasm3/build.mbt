///|
using @builder {
  type Register,
  type CircuitGate,
  type NumberValue,
  type BitTest,
  type BuildError,
  type GateStep,
  type Modifiers,
  type ResolvedCall,
  type Selection,
  type WireKind,
}

///|
/// Load an executable qubit circuit from OpenQASM 3 source.
/// `stdgates.inc` is built in. Other includes search `include_path` in order.
/// The limits bound circuit wires and work spent expanding gate calls.
pub fn loads(
  source : String,
  include_path~ : ArrayView[String] = [],
  max_wires~ : Int32 = 100_000,
  max_instructions~ : Int32 = 100_000,
) -> @circuit.Circuit[@circuit.Qubit] raise CircuitImportError {
  let program = parse(source) catch { Syntax(d) => raise InvalidProgram(d) }
  program.to_circuit(include_path~, max_wires~, max_instructions~)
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
  sources : Array[(Int32, String, String)],
  include_path : ArrayView[String],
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

  b.global_statements(program, sources, include_path, [])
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
    if symbol is (Decl(Wires(r)) | ArrayData(_, _, Some(r))) &&
      r.kind == kind &&
      !r.scalar {
      data = data.add(
        r.name,
        ReadOnlyArray::from_array(wires[r.base:r.base + r.size]),
      )
    }
  }
  data
}

///|
fn Builder::global_statements(
  b : Builder,
  program : Program,
  sources : Array[(Int32, String, String)],
  include_path : ArrayView[String],
  stack : Array[String],
) -> Unit raise BuildError {
  if program.version is Some(v) && !(v.value is ("3" | "3.0" | "3.1")) {
    raise v.span.build_error("unsupported OpenQASM version")
  }
  for stmt in program.statements {
    guard stmt.value is Include(path) else {
      b.global_statement(stmt)
      continue
    }
    let name = path.value[1:path.value.length() - 1].to_owned()
    if name == "stdgates.inc" {
      for (name, gate) in @builder.standard_gates {
        b.symbols.bind({ value: name[:], span: path.span, }, Decl(Gate(gate)))
      }
      continue
    }
    guard stack.length() < 64 && !stack.contains(name) else {
      raise path.span.build_error(
        "cyclic or excessively nested include '\{name}'",
      )
    }
    guard @qasm.read_include(include_path, name) is Some(source) else {
      raise path.span.build_error("could not resolve include '\{name}'")
    }
    let included = parse_include(sources, name, source, path.span)
    stack.push(name)
    b.global_statements(included, sources, include_path, stack)
    ignore(stack.pop())
  }
}

///|
fn Builder::global_statement(
  b : Builder,
  stmt : Spanned[Stmt],
) -> Unit raise BuildError {
  match stmt.value {
    QuantumDecl(ty, name) | LegacyDecl(ty, name) => ignore(b.register(ty, name))
    ClassicalDecl(ty, name, init) if ty.value is ArrayType(_, _) =>
      b.declare_array(ty, name, init)
    ClassicalDecl(ty, name, init) if !(ty.value is Duration) => {
      let target = b.register(ty, name)
      if init is Some(i) {
        guard i.value is Value(value) else {
          raise i.span.build_error("expected a measurement initializer")
        }
        b.assign_measurement(value, target)
      }
    }
    Input(ty, name) => {
      let input_type = resolve_type(ty, b.symbols)
      guard input_type is (Float(_) | Angle(_)) else {
        raise ty.span.build_error("expected a float or angle input")
      }
      let param = @circuit.Parameter::new(name.value.to_owned())
      b.symbols.bind(
        name,
        Input(
          Symbolic(Fixed({ value: param.expr(), integer: false, }), input_type),
        ),
      )
    }
    GateDef(def) => b.define_gate(def)
    Def(def) => b.define_subroutine(def)
    _ => b.statement(stmt)
  }
}

///|
fn Builder::statement(
  b : Builder,
  stmt : Spanned[Stmt],
) -> Unit raise BuildError {
  match stmt.value {
    ClassicalDecl(ty, name, init) if ty.value is Duration => {
      guard init is Some({ value: Value({ value: Expression(expr), .. }), .. }) &&
        b.eval(expr) is Duration(t) else {
        raise ty.span.build_error("expected a duration initializer")
      }
      b.symbols.bind(name, Decl(Duration(t)))
    }
    Constant(ty, name, init) => {
      let target = resolve_type(ty, b.symbols)
      let value = eval_constant(b.symbols, init)
      b.symbols.bind(
        name,
        Const(value.convert(target, init.span.source_range())),
      )
    }
    Alias(name, parts) =>
      b.symbols.bind(name, Decl(Alias(b.resolve_alias(name, parts))))
    Assignment(target, op, value) => {
      match b.symbols.resolve(target.value.name.value.to_owned()) {
        Some(ArrayData(ArrayRef(_, _, mutable=false), _, _)) =>
          raise op.span.build_error("cannot assign to a readonly array")
        Some(ArrayData(_, array, _)) if value.value is Expression(expr) =>
          return assign_array(
            b.symbols,
            subscript(array, target.value.indices, e => b.eval(e)),
            op,
            expr,
            e => b.eval(e),
          )
        Some(Local(_, _)) => return b.assign_local(target, op, value)
        _ => ()
      }
      let dest = b.select(target.value, Classical)
      guard op.value is Assign else {
        if value.value is Expression(expr) {
          check_assignment(op, bit_type(dest), expr_type(b.symbols, expr))
        }
        raise stmt.span.build_error(
          "only measurement assignments are supported",
        )
      }
      b.assign_measurement(value, dest)
    }
    Measure(source, target) =>
      b.measure(
        b.operand(source),
        source.span,
        target.map(t => b.select(t.value, Classical)),
      )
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
    Expression({ value: Call(name, args), .. }) =>
      if b.call_subroutine(name, args.value) is Measurement(qs, span) {
        b.measure(qs, span, None)
      }
    Scope(_) => b.block(stmt)
    Box(width, body) => {
      let duration = width.map(expr => b.duration(expr))
      b.budget.reserve(1, stmt.span.source_range())
      let sub = { ..b, ops: [], phases: [], }
      sub.block({ value: Scope(body.value), span: body.span, })
      let circuit = sub.finish_block(body.span)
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
fn Builder::eval(
  b : Builder,
  expr : Spanned[Expr],
  depth~ : Int32 = 0,
) -> EvalValue raise BuildError {
  guard depth < 256 else {
    raise expr.span.build_error("expression is too deeply nested")
  }
  fn eval(e : Spanned[Expr]) -> EvalValue raise BuildError {
    b.eval(e, depth=depth + 1)
  }
  match expr.value {
    Identifier(name) => eval_name(b.symbols, name, expr.span, false)
    Group(inner) => eval(inner)
    Cast(ty, arg) =>
      eval(arg).convert(
        resolve_type(ty, b.symbols),
        expr.span.source_range(),
        explicit=true,
      )
    Unary({ value: Neg, .. }, { value: Literal(Integer(text)), .. }) =>
      integer_literal(text, expr.span, negative=true)
    Unary(op, arg) => eval_unary(eval(arg), op)
    Binary(op, left, right) => {
      let lhs = eval(left)
      if short_circuit(b.symbols, lhs, op, right) is Some(result) {
        return result
      }
      eval_binary(lhs, op, eval(right))
    }
    Call({ value: "sizeof", .. }, args) =>
      eval_sizeof(b.symbols, args.value, expr.span, eval)
    Index(_, _) if b.symbols.base_symbol(expr) is Some(ArrayData(_, _, _)) =>
      eval_array(b.symbols, expr, eval).read(expr.span.source_range())
    Call(name, args) => {
      guard b.symbols.resolve(name.value.to_owned())
        is Some(Routine(_, _, _, _)) else {
        return @semantic.eval_builtin(
          name.value,
          args.value.map(eval),
          expr.span.source_range(),
        )
      }
      guard !(b.symbols.scope.kind is Definition) else {
        raise name.span.build_error("subroutine call is not allowed here")
      }
      guard b.call_subroutine(name, args.value) is Scalar(value) else {
        raise name.span.build_error("expected a classical value")
      }
      value
    }
    Index(base, { value: Items([Single(i)]), .. }) =>
      eval(base).index(eval(i), base.span.source_range(), i.span.source_range())
    Literal(literal) => eval_literal(literal, expr.span)
    _ => raise expr.span.build_error("unsupported constant expression")
  }
}

///|
fn Builder::eval_integer(
  b : Builder,
  expr : Spanned[Expr],
) -> Int32 raise BuildError {
  b.eval(expr).integer(expr.span.source_range())
}

///|
fn Builder::duration(
  b : Builder,
  expr : Spanned[Expr],
) -> @circuit.Duration raise BuildError {
  guard b.eval(expr) is Duration(value) else {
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
  let (kind, width) : (WireKind, Int32?) = match resolve_type(ty, b.symbols) {
    Qubit(w) => (Quantum, w)
    Bit(w) => (Classical, w)
    _ => raise ty.span.build_error("expected a qubit or bit declaration")
  }
  let r = b.allocate_register(kind, width, name)
  b.symbols.bind(name, Decl(Wires(r)))
  if r.scalar {
    Single(r, 0)
  } else {
    Whole(r)
  }
}

///|
fn Builder::allocate_register(
  b : Builder,
  kind : WireKind,
  width : Int32?,
  name : Spanned[StringView],
) -> Register raise BuildError {
  let size = width.unwrap_or(1)
  guard size <= b.max_wires - b.qubit_count() - b.nc else {
    raise name.span.build_error("wire limit exceeded")
  }
  let base = if kind == Quantum { b.qubit_count() } else { b.nc }
  let r : @builder.Register = {
    kind,
    base,
    size,
    name: name.value.to_owned(),
    scalar: width is None,
  }
  if kind == Quantum {
    b.virtual_count += size
  } else {
    b.nc += size
  }
  r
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
  qs : Selection,
  span : Span,
  target : Selection?,
) -> Unit raise BuildError {
  let width = qs.width()
  if target is Some(t) && !bit_type(qs).can_assign_to(bit_type(t)) {
    raise span.build_error("measurement widths must match")
  }
  b.budget.reserve(width, span.source_range())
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
      e => raise span.build_error(@debug.to_string(e))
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
        let width = n.map(e => b.eval_integer(e)).unwrap_or(1)
        guard width > 0 && width <= call.operands.length() - controls.length() else {
          raise m.span.build_error("invalid number of control operands")
        }
        let bit = if m.value is Control(_) { 1U } else { 0U }
        for _ in 0..<width {
          controls.push(bit)
        }
      }
      Power(expr) => {
        let n = b.eval_integer(expr)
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
    arguments: args.map(e => b.eval(e).numeric(e.span.source_range())),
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
fn Builder::define_subroutine(
  b : Builder,
  def : Subroutine,
) -> Unit raise BuildError {
  let result = def.result.map(ty => resolve_type(ty, b.symbols)).unwrap_or(Void)
  let types = def.parameters.map(p => resolve_type(p.value.ty, b.symbols))
  check_returns(b.symbols, def, types, result)
  b.symbols.bind(def.name, Routine(def, types, result, b.symbols.next_id))
}

///|
fn Builder::argument(
  b : Builder,
  expr : Spanned[Expr],
  target : @semantic.Type,
) -> Symbol raise BuildError {
  if target is ArrayRef(_, _, ..) {
    return ArrayData(
      target,
      eval_array(b.symbols, expr, e => b.eval(e), target~),
      None,
    )
  }
  if target is Qubit(_) {
    let wires = b.wire_expr(expr)
    guard selection_type(wires) == target else {
      raise expr.span.build_error(
        "expected a qubit argument of the declared size",
      )
    }
    return Decl(Alias(wires))
  }
  let value = b.eval(expr)
  guard value.ty().can_assign_to(target) else {
    raise expr.span.build_error("incompatible subroutine argument type")
  }
  Local(target, Ref(Some(value.coerce(target, expr.span.source_range()))))
}

///|
fn Builder::call_subroutine(
  b : Builder,
  name : Spanned[StringView],
  args : Array[Spanned[Expr]],
) -> CallResult raise BuildError {
  let key = name.value.to_owned()
  guard b.symbols.resolve(key) is Some(Routine(def, types, result, limit)) else {
    raise name.span.build_error("unknown subroutine '\{key}'")
  }
  guard args.length() == types.length() else {
    raise name.span.build_error(
      "expected \{types.length()} arguments for '\{key}'",
    )
  }
  guard b.symbols.scope.call_depth() < 128 else {
    raise name.span.build_error("subroutine calls are too deeply nested")
  }
  b.budget.reserve(1, name.span.source_range())
  // Evaluate every argument before any parameter can hide a caller's name.
  let values = args.mapi((i, expr) => b.argument(expr, types[i]))
  check_array_overlap(values, args)
  b.symbols.enter(Call(limit))
  defer b.symbols.leave()
  for i, p in def.parameters {
    b.symbols.bind(p.value.name, values[i])
  }
  match b.run_statements(def.body.value, result) {
    Returned(value) => value
    Next if result is Void => Void
    Next => raise def.name.span.build_error("missing subroutine return value")
    Break | Continue => raise name.span.build_error("loop jump outside a loop")
  }
}

///|
priv enum Flow {
  Next
  Break
  Continue
  Returned(CallResult)
}

///|
fn Builder::run_statements(
  b : Builder,
  stmts : Array[Spanned[Stmt]],
  result : @semantic.Type,
) -> Flow raise BuildError {
  for stmt in stmts {
    let flow = b.run_statement(stmt, result)
    if !(flow is Next) {
      return flow
    }
  }
  Next
}

///|
fn Builder::run_block(
  b : Builder,
  body : Spanned[Stmt],
  result : @semantic.Type,
) -> Flow raise BuildError {
  b.symbols.enter(Block)
  defer b.symbols.leave()
  match body.value {
    Scope(stmts) => b.run_statements(stmts, result)
    _ => b.run_statement(body, result)
  }
}

///|
fn Builder::run_statement(
  b : Builder,
  stmt : Spanned[Stmt],
  result : @semantic.Type,
) -> Flow raise BuildError {
  match stmt.value {
    ClassicalDecl(ty, name, init) => {
      let target = resolve_type(ty, b.symbols)
      let value = init.map(i => {
        b.eval(local_initializer(i)).coerce(target, i.span.source_range())
      })
      b.symbols.bind(name, Local(target, Ref(value)))
      Next
    }
    Return(None) => Returned(Void)
    Return(Some(value)) => Returned(b.return_value(value, result))
    Break => Break
    Continue => Continue
    Scope(_) => b.run_block(stmt, result)
    If(cond, yes, no) if needs_interpreter(stmt) => {
      guard b.predicate(cond, 0) is Known(taken) else {
        raise cond.span.build_error(
          "subroutine control flow depends on a runtime value",
        )
      }
      if taken {
        b.run_block(yes, result)
      } else if no is Some(other) {
        b.run_block(other, result)
      } else {
        Next
      }
    }
    For(ty, name, domain, body) if needs_interpreter(body) =>
      b.run_for(ty, name, domain, body, result)
    While(cond, body) if needs_interpreter(body) =>
      b.run_while(cond, body, result, b.pure_predicate(cond, 0))
    Switch(cond, arms) if needs_interpreter(stmt) => {
      guard b.switch_target(cond) is Constant(target) else {
        raise cond.span.build_error(
          "subroutine control flow depends on a runtime value",
        )
      }
      if selected_case(b.symbols, target, arms, cond.span) is Some(body) {
        b.run_block(body, result)
      } else {
        Next
      }
    }
    _ => {
      b.statement(stmt)
      Next
    }
  }
}

///|
fn Builder::assign_local(
  b : Builder,
  dest : Spanned[LValue],
  op : Spanned[AssignOp],
  value : Spanned[Value],
) -> Unit raise BuildError {
  let name = dest.value.name
  let (ty, cell) = b.symbols.resolve_local(name)
  guard value.value is Expression(expr) else {
    raise value.span.build_error(
      "cannot store a measurement in a local variable",
    )
  }
  let span = dest.span.source_range()
  if local_index(dest) is Some(i) {
    let base = eval_name(b.symbols, name.value, name.span, false)
    let index = b.eval(i)
    let bit = base.index(index, span, i.span.source_range())
    let updated = assigned_value(Some(bit), op, b.eval(expr)).coerce(
      Bit(None),
      op.span.source_range(),
    )
    if bit.truth(span) != updated.truth(span) {
      let (bits, width) = base.bit_pattern(span)
      let n = index.integer(span)
      let shift = if n < 0 { n + width } else { n }
      cell.val = Some(base.with_bits(bits ^ (1N << shift), width, span))
    }
  } else {
    cell.val = Some(
      assigned_value(cell.val, op, b.eval(expr)).coerce(
        ty,
        op.span.source_range(),
      ),
    )
  }
}

///|
fn Builder::run_while(
  b : Builder,
  cond : Spanned[Expr],
  body : Spanned[Stmt],
  result : @semantic.Type,
  initial : Predicate,
) -> Flow raise BuildError {
  for condition = initial {
    guard condition is Known(taken) else {
      raise cond.span.build_error(
        "subroutine control flow depends on a runtime value",
      )
    }
    if !taken {
      return Next
    }
    b.budget.reserve(1, cond.span.source_range())
    let flow = {
      b.symbols.enter(Loop)
      defer b.symbols.leave()
      b.run_statement(body, result)
    }
    match flow {
      Returned(_) => return flow
      Break => return Next
      Next | Continue => continue b.pure_predicate(cond, 0)
    }
  }
}

///|
fn Builder::run_for(
  b : Builder,
  ty : Spanned[Type],
  name : Spanned[StringView],
  domain : Spanned[Iteration],
  body : Spanned[Stmt],
  result : @semantic.Type,
) -> Flow raise BuildError {
  let index = loop_type(ty, domain.value, b.symbols)
  let (count, value) = b.loop_values(domain, index)
  for i in 0..<count {
    b.budget.reserve(1, domain.span.source_range())
    b.symbols.enter(Loop)
    defer b.symbols.leave()
    b.symbols.bind(name, value(i))
    match b.run_statement(body, result) {
      Returned(_) as flow => return flow
      Break => break
      Next | Continue => continue
    }
  }
  Next
}

///|
priv enum CallResult {
  Void
  Scalar(EvalValue)
  // A measurement needs the caller's destination before it can be emitted.
  Measurement(Selection, Span)
}

///|
fn Builder::eval_value(
  b : Builder,
  value : Spanned[Value],
) -> CallResult raise BuildError {
  match value.value {
    Measure(source) => Measurement(b.operand(source), source.span)
    Expression(expr) => {
      let mut inner = expr
      while inner.value is Group(child) {
        inner = child
      }
      if inner.value is Call(name, args) &&
        b.symbols.resolve(name.value.to_owned()) is Some(Routine(_, _, _, _)) {
        return b.call_subroutine(name, args.value)
      }
      Scalar(b.eval(expr))
    }
  }
}

///|
fn Builder::return_value(
  b : Builder,
  value : Spanned[Value],
  result : @semantic.Type,
) -> CallResult raise BuildError {
  match b.eval_value(value) {
    Measurement(qs, span) if bit_type(qs).can_assign_to(result) =>
      Measurement(qs, span)
    Scalar(v) if v.ty().can_assign_to(result) =>
      Scalar(v.coerce(result, value.span.source_range()))
    _ => raise value.span.build_error("incompatible subroutine return type")
  }
}

///|
fn Builder::assign_measurement(
  b : Builder,
  value : Spanned[Value],
  target : Selection,
) -> Unit raise BuildError {
  guard b.eval_value(value) is Measurement(qs, span) else {
    raise value.span.build_error("expected a measurement result")
  }
  b.measure(qs, span, Some(target))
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
priv enum Predicate {
  // Can be evaluated during compilation.
  Known(Bool)
  // Depends on runtime measurement results
  Dynamic(&@circuit.Condition)
}

///|
fn Builder::is_wire(b : Builder, expr : Spanned[Expr]) -> Bool {
  match b.symbols.base_symbol(expr) {
    Some(Decl(Wires(_) | Alias(_))) => true
    Some(ArrayData(_, view, Some(_))) => view.is_uninitialized()
    _ => false
  }
}

///|
fn Builder::pure_predicate(
  b : Builder,
  expr : Spanned[Expr],
  depth : Int32,
) -> Predicate raise BuildError {
  let sub = { ..b, ops: [], phases: [], }
  let writes = b.symbols.array_writes
  let result = sub.predicate(expr, depth)
  b.symbols.check_writes(writes, expr.span)
  guard sub.ops.is_empty() && sub.phases.is_empty() else {
    raise expr.span.build_error(
      "this condition cannot execute circuit instructions",
    )
  }
  result
}

///|
fn Builder::predicate(
  b : Builder,
  expr : Spanned[Expr],
  depth : Int32,
) -> Predicate raise BuildError {
  guard depth < 256 else {
    raise expr.span.build_error("condition is too deeply nested")
  }
  match expr.value {
    Group(inner) => b.predicate(inner, depth + 1)
    Unary({ value: LogicalNot, .. }, x) =>
      match b.predicate(x, depth + 1) {
        Known(value) => Known(!value)
        Dynamic(predicate) =>
          Dynamic(@circuit.MeasurementCondition::Not(predicate))
      }
    Binary(op, l, r) if op.value is (LogicalAnd | LogicalOr) => {
      let is_and = op.value is LogicalAnd
      let left = b.predicate(l, depth + 1)
      if left is Known(value) && value != is_and {
        ignore(binary_type(op, Bool, expr_type(b.symbols, r)))
        return left
      }
      let right = if left is Dynamic(_) {
        b.pure_predicate(r, depth + 1)
      } else {
        b.predicate(r, depth + 1)
      }
      match (left, right) {
        (Known(_), _) => right
        (_, Known(value)) => if value == is_and { left } else { right }
        (Dynamic(a), Dynamic(z)) =>
          if is_and {
            Dynamic(@circuit.MeasurementCondition::And(a, z))
          } else {
            Dynamic(@circuit.MeasurementCondition::Or(a, z))
          }
      }
    }
    Binary(op, l, r) if op.value is (Equal | NotEqual) && b.is_wire(l) => {
      let bits = b.select(indexed_name(l), Classical)
      let rhs = b.eval(r)
      ignore(binary_type(op, bit_type(bits), rhs.ty()))
      let value = match rhs {
        Boolean(v) => if v { 1 } else { 0 }
        Bits(n, w) if w.unwrap_or(1) == bits.width() && n.bit_length() <= 31 =>
          n.to_int()
        v => v.integer(r.span.source_range())
      }
      guard value >= 0 else {
        raise r.span.build_error("expected a nonnegative bit value")
      }
      let condition = BitTest::{ bits, expected: Some(value), }
      if op.value is Equal {
        Dynamic(condition)
      } else {
        Dynamic(@circuit.MeasurementCondition::Not(condition))
      }
    }
    _ if b.is_wire(expr) =>
      Dynamic(BitTest::{
        bits: b.select(indexed_name(expr), Classical),
        expected: None,
      })
    _ => {
      let value = b.eval(expr)
      guard value.ty() is (Bool | Bit(_)) else {
        raise expr.span.build_error("expected a Boolean or bit condition")
      }
      Known(value.truth(expr.span.source_range()))
    }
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
  let writes = b.symbols.array_writes
  sub.block(s, kind~)
  b.symbols.check_writes(writes, s.span)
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
  let condition = match b.predicate(cond, 0) {
    Known(true) => return b.block(yes)
    Known(false) => {
      if no is Some(other) {
        b.block(other)
      }
      return
    }
    Dynamic(predicate) => predicate
  }
  b.budget.reserve(1, cond.span.source_range())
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
    Cast(ty, arg) if b.is_wire(arg) => {
      let target = resolve_type(ty, b.symbols)
      guard target is (Int(size) | UInt(size)) else {
        raise ty.span.build_error("expected an integer switch target")
      }
      let bits = b.select(indexed_name(arg), Classical)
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
    _ => Constant(b.eval_integer(expr))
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
  if target is Constant(n) {
    if selected_case(b.symbols, n, arms, cond.span) is Some(body) {
      b.block(body)
    }
    return
  }
  let cases = []
  let mut default = None
  for arm in arms {
    guard default is None else {
      raise arm.span.build_error("default must appear once and last")
    }
    match arm.value {
      Case(values, body) => {
        let labels = values.map(v => eval_const_integer(b.symbols, v))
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
  let condition = match b.pure_predicate(cond, 0) {
    Known(_) as initial => return ignore(b.run_while(cond, body, Void, initial))
    Dynamic(predicate) => predicate
  }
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
  on_read~ : () -> Unit = () => (),
) -> (Int32, (Int32) -> Symbol raise BuildError) raise BuildError {
  match domain.value {
    Set(items) => {
      let values = items.map(item => {
        let value = b.eval(item)
        if value is Integer(n, _) &&
          ty is (Int(_) | UInt(_)) &&
          !ty.fits_integer(n) {
          raise item.span.build_error(
            "value does not fit the loop variable type",
          )
        }
        value.coerce(ty, item.span.source_range())
      })
      (values.length(), i => Index(values[i], on_read))
    }
    Range(bounds) => {
      guard bounds.value.start is Some(a) && bounds.value.stop is Some(z) else {
        raise bounds.span.build_error("expected both loop bounds")
      }
      let start = b.eval_integer(a).to_int64()
      let stop = b.eval_integer(z).to_int64()
      let step = bounds.value.step
        .map(e => b.eval_integer(e))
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
      (n, i => Index(Integer(value(i), ty), on_read))
    }
    Expression(expr) if b.is_wire(expr) => {
      let source = indexed_name(expr)
      let bits = b.select(source, Classical)
      if bits is Single(_, _) &&
        !(source.indices.is_empty() &&
        b.symbols.resolve(source.name.value.to_owned()) is Some(Decl(Alias(_)))) {
        raise expr.span.build_error(
          "expected a bit register or classical alias",
        )
      }
      // Each condition must read its own measurement when the circuit runs.
      (
        bits.width(),
        i => {
          let (reg, bit) = bits.at(i)
          Decl(Alias(Single(reg, bit)))
        },
      )
    }
    Expression(expr) => {
      let view = eval_array(b.symbols, expr, e => b.eval(e))
      let span = expr.span.source_range()
      (
        view.shape[0],
        i => {
          let element = view.read_at(i, span)
          Local(ty, Ref(Some(element.coerce(ty, span))))
        },
      )
    }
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
  let index_type = loop_type(ty, domain.value, b.symbols)
  // Each iteration can bind a different classical wire or array element.
  let mut used = domain.value is Expression(_)
  let (count, value) = b.loop_values(domain, index_type, on_read=() => {
    used = true
  })
  b.budget.reserve(1, domain.span.source_range())
  if count == 0 {
    return
  }
  fn iteration(current : Symbol) -> Builder raise BuildError {
    b.symbols.enter(Loop)
    defer b.symbols.leave()
    b.symbols.bind(name, current)
    let sub = { ..b, ops: [], phases: [], }
    sub.block_contents(body)
    sub
  }
  let writes = b.symbols.array_writes
  let first = iteration(value(0))
  if !used && writes == b.symbols.array_writes {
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
fn Builder::wire_expr(
  b : Builder,
  expr : Spanned[Expr],
) -> Selection raise BuildError {
  match expr.value {
    Group(inner) => b.wire_expr(inner)
    HardwareQubit(text) =>
      b.operand({ value: Hardware(text), span: expr.span, })
    _ => b.resolve_wires(indexed_name(expr))
  }
}

///|
fn Builder::resolve_alias(
  b : Builder,
  name : Spanned[StringView],
  parts : Array[Spanned[Expr]],
) -> Selection raise BuildError {
  guard !parts.is_empty() else { raise name.span.build_error("empty alias") }
  if parts is [part] {
    return b.wire_expr(part)
  }
  let mut ty : @semantic.Type? = None
  let seen = Map([])
  let items = []
  for part in parts {
    let selected = b.wire_expr(part)
    let current = selection_type(selected)
    ty = Some(
      if ty is Some(prev) {
        @semantic.concat_type(prev, current, part.span.source_range())
      } else {
        current
      },
    )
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
    Some(Decl(Wires(r))) | Some(ArrayData(_, _, Some(r))) =>
      if r.scalar {
        Single(r, 0)
      } else {
        Whole(r)
      }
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
  match eval_indices(idx, e => b.eval(e)) {
    [Single(value, span)] => {
      let (r, i) = source.at(@semantic.normalized_index(value, n, span))
      Single(r, i)
    }
    [Set(values)] => {
      let indices = @semantic.index_set(values, n, idx.span.source_range())
      View(ReadOnlyArray::from_array(indices.map(i => source.at(i))))
    }
    [Range(first, step, last, span)] => {
      let (start, count) = @semantic.slice_range(first, step, last, n, span)
      if start == 0 && step == 1 && count == n {
        return source
      }
      View(ReadOnlyArray::makei(count, i => source.at(start + i * step)))
    }
    _ => raise idx.span.build_error("expected a one-dimensional wire selection")
  }
}

///|
fn Builder::declare_array(
  b : Builder,
  ty : Spanned[Type],
  name : Spanned[StringView],
  init : Spanned[Initializer]?,
) -> Unit raise BuildError {
  guard resolve_type(ty, b.symbols) is ArrayType(element, shape) else {
    raise ty.span.build_error("expected an array")
  }
  // One-dimensional bit arrays can also serve as measurement registers.
  let reg = if element is Bit(None) && shape.length() == 1 {
    Some(b.allocate_register(Classical, Some(shape[0]), name))
  } else {
    None
  }
  if reg is Some(r) &&
    init is Some({ value: Value(value), .. }) &&
    (
      value.value is Measure(_) ||
      value.value is Expression({ value: Call(_, _), .. })
    ) {
    b.assign_measurement(value, Whole(r))
    return b.symbols.bind(name, Decl(Wires(r)))
  }
  let view = @semantic.ArrayRef::new(
    element,
    shape,
    b.budget,
    ty.span.source_range(),
  )
  if init is Some(value) {
    initialize_array(b.symbols, view, value, e => b.eval(e))
  }
  b.symbols.bind(
    name,
    ArrayData(ArrayRef(element, Sizes(shape), mutable=true), view, reg),
  )
}
