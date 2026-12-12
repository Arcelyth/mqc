///|
/// The parser state for an OpenQASM 2.0 source file.
/// See grammar: https://arxiv.org/html/1707.03429#A1
///
/// The parser consumes tokens from the lexer, maintains a symbol table,
/// and produces a flat sequence of circuit instructions.
priv struct Parser {
  mut lexer : Lexer
  symbols : Map[String, Symbol]
  mut num_qubits : Int32
  mut num_clbits : Int32
  instructions : Array[@circuit.Instruction[@circuit.Qubit]]
  /// Optional callback used to resolve include paths.
  resolve_include : ((String) -> String?)?
  includes : Array[String]
  max_wires : Int32
  /// Remaining expanded instructions.
  mut remaining : Int32
}

///|
/// Create a parser for one OpenQASM 2.0 source. The resolver supplies source
/// for custom includes. The limits apply to declared wires and expanded
/// instructions.
fn Parser::new(
  source : String,
  resolve_include? : (String) -> String?,
  max_wires~ : Int32 = 100_000,
  max_instructions~ : Int32 = 100_000,
) -> Parser {
  {
    lexer: Lexer::new(source),
    symbols: {
      "U": Gate(u_gate),
      "CX": Gate(fixed_gate(@gate.StandardGate::CX)),
    },
    num_qubits: 0,
    num_clbits: 0,
    instructions: [],
    resolve_include,
    includes: [],
    max_wires,
    remaining: max_instructions,
  }
}

///|
/// Consume the source and build a circuit.
fn Parser::parse(
  self : Parser,
) -> @circuit.Circuit[@circuit.Qubit] raise Qasm2Error {
  let start = self.lexer.peek().span
  guard self.max_wires >= 0 && self.remaining >= 0 else {
    raise start.error("parser limits must be nonnegative")
  }
  ignore(self.expect(OpenQasm, "'OPENQASM'"))
  let version = self.expect(Real, "version 2.0")
  guard self.text(version) == "2.0" else {
    raise version.span.error("only OpenQASM version 2.0 is supported")
  }
  ignore(self.expect(Semicolon, "';'"))
  let first_statement = self.lexer.peek()
  guard first_statement.kind != Eof else {
    raise first_statement.span.error(
      "expected a statement after the version header",
    )
  }

  self.program()
  let qubits = Array::makei(self.num_qubits, qubit)
  let clbits = Array::makei(self.num_clbits, clbit)
  let mut qregs = @circuit.RegisterData::new()
  let mut cregs = @circuit.RegisterData::new()
  for _, symbol in self.symbols {
    if symbol is WireRegister(r) {
      let end = r.start + r.size
      match r.kind {
        Quantum =>
          qregs = qregs.add(
            r.name,
            ReadOnlyArray::from_array(qubits[r.start:end]),
          )
        Classical =>
          cregs = cregs.add(
            r.name,
            ReadOnlyArray::from_array(clbits[r.start:end]),
          )
      }
    }
  }
  try {
    let circuit = @circuit.Circuit::new(qubits, clbits~, qregs~, cregs~)
    circuit.extend_ops(self.instructions)
    circuit
  } catch {
    error => raise start.error(@debug.to_string(error))
  }
}

///|
priv enum Symbol {
  WireRegister(Register)
  Gate(GateDefinition)
}

///|
/// Returns the source text corresponding to a token.
fn Parser::text(self : Parser, token : Token) -> StringView {
  self.lexer.source[token.span.start:token.span.end]
}

///|
/// Consumes the next token and checks that it has the expected kind.
///
/// Raises a syntax error when the token does not match.
///
/// `description` is used to generate a human-readable error message.
fn Parser::expect(
  self : Parser,
  kind : TokenKind,
  description : String,
) -> Token raise Qasm2Error {
  let token = self.lexer.next()
  guard token.kind == kind else {
    let found = if token.kind == Eof {
      "end of input"
    } else {
      "'\{self.text(token)}'"
    }
    raise token.span.error("expected \{description}, found \{found}")
  }
  token
}

///|
/// Consumes the token and returns true when it matches.
fn Parser::eat(self : Parser, kind : TokenKind) -> Bool raise Qasm2Error {
  guard self.lexer.peek().kind == kind else { return false }
  ignore(self.lexer.next())
  true
}

///|
/// Parses a nonnegative integer literal.
fn Parser::natural(self : Parser) -> Int32 raise Qasm2Error {
  let token = self.expect(Integer, "a nonnegative integer")
  @string.parse_int(self.text(token)) catch {
    _ => raise token.span.error("integer out of range")
  }
}

///|
fn Parser::emit(
  self : Parser,
  instructions : Array[@circuit.Instruction[@circuit.Qubit]],
  operation : @circuit.Operation[@circuit.Qubit],
  qubits : Array[@circuit.Qubit],
  span : Span,
) -> Unit raise Qasm2Error {
  self.reserve(span)
  let instruction = @circuit.Instruction::new(operation, qubits) catch {
    error => raise span.error(@debug.to_string(error))
  }
  instructions.push(instruction)
}

///|
/// Inserts a symbol into the symbol table.
fn Parser::declare_symbol(
  self : Parser,
  name : String,
  symbol : Symbol,
  span : Span,
) -> Unit raise Qasm2Error {
  guard !self.symbols.contains(name) else {
    raise span.error("'\{name}' is already declared")
  }
  self.symbols[name] = symbol
}

///|
/// Parses the top-level OpenQASM program.
fn Parser::program(self : Parser) -> Unit raise Qasm2Error {
  while self.lexer.peek().kind != Eof {
    let token = self.lexer.next()
    match token.kind {
      Include => self.include_source()
      Qreg => self.declare_register(Quantum)
      Creg => self.declare_register(Classical)
      Gate => self.declare_gate(is_opaque=false)
      Opaque => self.declare_gate(is_opaque=true)
      Barrier => {
        let wires = Map([])
        for operand in self.operands() {
          for i in 0..<operand.width() {
            wires[qubit(operand.at(i))] = ()
          }
        }
        ignore(self.expect(Semicolon, "';'"))
        if !wires.is_empty() {
          self.emit(
            self.instructions,
            Barrier,
            wires.keys().collect(),
            token.span,
          )
        }
      }
      If => self.if_statement(token.span)
      _ => ignore(self.quantum_operation(token, self.instructions))
    }
  }
}

///|
fn Parser::include_source(self : Parser) -> Unit raise Qasm2Error {
  let path = self.expect(Path, "a quoted include path")
  let name = self.lexer.source[path.span.start + 1:path.span.end - 1].to_owned()
  ignore(self.expect(Semicolon, "';'"))
  // qelib1.inc contains the standard OpenQASM 2.0 gate definitions.
  if name == "qelib1.inc" {
    for entry in qelib1 {
      let (name, gate) = entry
      self.declare_symbol(name, Gate(gate), path.span)
    }
    return
  }

  // Check for recursive includes and excessive nesting depth.
  guard self.includes.length() < 64 && !self.includes.contains(name) else {
    raise path.span.error("cyclic or excessively nested include '\{name}'")
  }
  guard self.resolve_include is Some(resolve) && resolve(name) is Some(source) else {
    raise path.span.error("could not resolve include '\{name}'")
  }
  let previous = self.lexer
  self.lexer = Lexer::new(source)
  self.includes.push(name)
  self.program() catch {
    Lex(message~, line~, column~) =>
      raise Lex(message="in '\{name}': \{message}", line~, column~)
    Parse(message~, line~, column~) =>
      raise Parse(message="in '\{name}': \{message}", line~, column~)
  }
  ignore(self.includes.pop())
  self.lexer = previous
}

///|
fn Parser::reserve(self : Parser, span : Span) -> Unit raise Qasm2Error {
  guard self.remaining > 0 else {
    raise span.error("expanded circuit exceeds max_instructions")
  }
  self.remaining -= 1
}

///|
/// Parses a quantum or classical register declaration.
///
/// For example:
///
/// ```qasm
/// qreg q[3];
/// creg c[2];
/// ```
fn Parser::declare_register(
  self : Parser,
  kind : RegisterKind,
) -> Unit raise Qasm2Error {
  let token = self.expect(Identifier, "a register name")
  let name = self.text(token).to_owned()
  ignore(self.expect(LeftBracket, "'['"))
  let size = self.natural()
  ignore(self.expect(RightBracket, "']'"))
  ignore(self.expect(Semicolon, "';'"))

  guard size <= self.max_wires - self.num_qubits - self.num_clbits else {
    raise token.span.error("register declarations exceed max_wires")
  }
  let start = match kind {
    Quantum => self.num_qubits
    Classical => self.num_clbits
  }
  self.declare_symbol(
    name,
    WireRegister({ name, kind, start, size, }),
    token.span,
  )
  match kind {
    Quantum => self.num_qubits += size
    Classical => self.num_clbits += size
  }
}

///|
fn Parser::register(
  self : Parser,
  kind : RegisterKind,
) -> Register raise Qasm2Error {
  let token = self.expect(Identifier, "a register name")
  let name = self.text(token).to_owned()
  guard self.symbols.get(name) is Some(WireRegister(register)) &&
    register.kind == kind else {
    let kind = if kind == Quantum { "quantum" } else { "classical" }
    raise token.span.error("'\{name}' is not a declared \{kind} register")
  }
  register
}

///|
/// Parses one register operand.
///
/// An operand can refer to an entire register or a single wire.
///
/// For example:
///
/// ```qasm
/// q
/// q[0]
/// c
/// c[1]
/// ```
fn Parser::operand(
  self : Parser,
  kind : RegisterKind,
) -> Operand raise Qasm2Error {
  let span = self.lexer.peek().span
  let register = self.register(kind)
  if self.eat(LeftBracket) {
    let index = self.natural()
    ignore(self.expect(RightBracket, "']'"))
    guard index < register.size else {
      raise span.error("index \{index} is out of range for '\{register.name}'")
    }
    { register, index: Some(index), }
  } else {
    { register, index: None, }
  }
}

///|
/// Parses a comma-separated list of register operands.
fn Parser::operands(self : Parser) -> Array[Operand] raise Qasm2Error {
  let operands = [self.operand(Quantum)]
  while self.eat(Comma) {
    operands.push(self.operand(Quantum))
  }
  operands
}

///|
/// Parses a quantum operation and returns the name of the register it writes, if any.
///
/// OpenQASM 2.0 quantum operations include:
///
/// ```qasm
/// U(pi/2, 0, pi) q[0];
/// CX q[0], q[1];
/// h q[0];
/// measure q[0] -> c[0];
/// reset q[0];
/// ```
fn Parser::quantum_operation(
  self : Parser,
  token : Token,
  instructions : Array[@circuit.Instruction[@circuit.Qubit]],
) -> String? raise Qasm2Error {
  let span = token.span
  match token.kind {
    Measure => {
      let source = self.operand(Quantum)
      ignore(self.expect(Arrow, "'->'"))
      let target = self.operand(Classical)
      ignore(self.expect(Semicolon, "';'"))
      guard (source.index is None) == (target.index is None) &&
        source.width() == target.width() else {
        raise span.error(
          "measurement requires two bits or two equally sized registers",
        )
      }

      for i in 0..<source.width() {
        self.reserve(span)
        let qubits = [qubit(source.at(i))]
        let key = bit_key(target.register.name, target.index.unwrap_or(i))
        let instruction = try {
          let measurement = @circuit.measure(qubits, key~)
          @circuit.Instruction::new(measurement.operation(), qubits, clbits=[
            clbit(target.at(i)),
          ])
        } catch {
          error => raise span.error(@debug.to_string(error))
        }
        instructions.push(instruction)
      }
      Some(target.register.name)
    }
    Reset => {
      let operand = self.operand(Quantum)
      ignore(self.expect(Semicolon, "';'"))
      for i in 0..<operand.width() {
        self.emit(
          instructions,
          Channel(reset_channel),
          [qubit(operand.at(i))],
          span,
        )
      }
      None
    }
    _ => {
      self.apply_gate(token, instructions)
      None
    }
  }
}

///|
/// Parses a classical conditional statement.
///
/// For example:
///
/// ```qasm
/// if (c == 1) x q[0];
/// if (c == 3) cx q[0], q[1];
/// ```
fn Parser::if_statement(self : Parser, span : Span) -> Unit raise Qasm2Error {
  ignore(self.expect(LeftParen, "'('"))
  let register = self.register(Classical)
  ignore(self.expect(EqualEqual, "'=='"))
  let literal = self.expect(Integer, "a nonnegative integer")
  let value = @string.parse_bigint(self.text(literal)) catch {
    _ => raise literal.span.error("invalid comparison value")
  }
  ignore(self.expect(RightParen, "')'"))

  let body = []
  let destination = self.quantum_operation(self.lexer.next(), body)
  if body.is_empty() {
    return
  }

  let condition = {
    register,
    expected: @bigint.BigInt::to_string(value, radix=2),
  }
  // Keep the guard around a measurement that writes the tested register.
  // A barrier inside a gate must also stay inside the guarded gate body.
  let branches = if body.length() == 1 ||
    destination == Some(register.name) ||
    body.iter().any(i => i.operation() is Barrier) {
    Iter::singleton(body)
  } else {
    body.iter().map(instruction => [instruction])
  }
  try {
    let empty = @circuit.Circuit::new([])
    for operations in branches {
      let branch = @circuit.Circuit::new([])
      branch.if_else(condition, @circuit.Circuit::from_op(operations), empty)
      self.instructions.push_iter(branch.instructions())
    }
  } catch {
    error => raise span.error(@debug.to_string(error))
  }
}

///|
/// Parse QASM2's formal parameters.
/// For example: the `theta`, `phi` in gate my_gate(theta, phi) a, b {...}
fn Parser::formals(self : Parser) -> Map[String, Int32] raise Qasm2Error {
  let names = Map([])
  while true {
    let token = self.expect(Identifier, "a formal argument name")
    let name = self.text(token).to_owned()
    guard !names.contains(name) else {
      raise token.span.error("duplicate formal argument '\{name}'")
    }
    names[name] = names.length()
    if !self.eat(Comma) {
      break
    }
  }
  names
}

///|
/// Parses a gate declaration or an opaque gate declaration.
///
/// Gate definition syntax:
///
/// ```qasm
/// gate my_gate(theta) a, b {
///   rx(theta) a;
///   cx a, b;
/// }
/// ```
fn Parser::declare_gate(
  self : Parser,
  is_opaque~ : Bool,
) -> Unit raise Qasm2Error {
  let token = self.expect(Identifier, "a gate name")
  let name = self.text(token).to_owned()
  let params = if self.eat(LeftParen) && !self.eat(RightParen) {
    let params = self.formals()
    ignore(self.expect(RightParen, "')'"))
    params
  } else {
    Map([])
  }

  let qubits = self.formals()
  for formal, _ in qubits {
    guard !params.contains(formal) else {
      raise token.span.error("duplicate formal argument '\{formal}'")
    }
  }
  let body = if is_opaque {
    ignore(self.expect(Semicolon, "';'"))
    Undefined(name)
  } else {
    ignore(self.expect(LeftBrace, "'{'"))
    Defined(self.gate_body(params, qubits))
  }
  self.declare_symbol(
    name,
    Gate({ num_params: params.length(), num_qubits: qubits.length(), body, }),
    token.span,
  )
}

///|
fn Parser::formal_operands(
  self : Parser,
  qubits : Map[String, Int32],
) -> Array[Int32] raise Qasm2Error {
  let operands = []
  while true {
    let token = self.expect(Identifier, "a formal qubit")
    let name = self.text(token).to_owned()
    guard qubits.get(name) is Some(index) else {
      raise token.span.error("'\{name}' is not a formal qubit")
    }
    operands.push(index)
    if !self.eat(Comma) {
      break
    }
  }
  operands
}

///|
fn Parser::resolve_gate(
  self : Parser,
  token : Token,
) -> GateDefinition raise Qasm2Error {
  guard token.is_gate() else {
    raise token.span.error("expected a gate invocation")
  }

  let name = self.text(token).to_owned()
  guard self.symbols.get(name) is Some(Gate(gate)) else {
    raise token.span.error("'\{name}' is not a declared gate")
  }
  gate
}

///|
fn Parser::arguments(
  self : Parser,
  token : Token,
  gate : GateDefinition,
  params : Map[String, Int32],
) -> Array[Expr] raise Qasm2Error {
  let arguments = []
  if token.kind != CX && self.eat(LeftParen) && !self.eat(RightParen) {
    arguments.push(self.expression(params, 0, 0))
    while self.eat(Comma) {
      arguments.push(self.expression(params, 0, 0))
    }
    ignore(self.expect(RightParen, "')'"))
  }
  guard arguments.length() == gate.num_params else {
    raise token.span.error(
      "expected \{gate.num_params} gate parameters, found \{arguments.length()}",
    )
  }
  arguments
}

///|
fn Parser::gate_body(
  self : Parser,
  params : Map[String, Int32],
  qubits : Map[String, Int32],
) -> Array[GateCall] raise Qasm2Error {
  let body = []
  while !self.eat(RightBrace) {
    let token = self.lexer.next()
    if token.kind == Barrier {
      let targets = Map([])
      for i in self.formal_operands(qubits) {
        targets[i] = ()
      }
      body.push(GateCall::Barrier(targets.keys().collect()))
      ignore(self.expect(Semicolon, "';'"))
      continue
    }
    let gate = self.resolve_gate(token)
    let arguments = self.arguments(token, gate, params)
    let operands = self.formal_operands(qubits)
    ignore(self.expect(Semicolon, "';'"))
    validate_gate_arity(gate, operands.length(), token.span)
    validate_distinct(operands, token.span)
    body.push(Apply(gate, arguments, operands))
  }
  body
}

///|
fn Parser::apply_gate(
  self : Parser,
  token : Token,
  instructions : Array[@circuit.Instruction[@circuit.Qubit]],
) -> Unit raise Qasm2Error {
  let span = token.span
  let gate = self.resolve_gate(token)
  let arguments = self
    .arguments(token, gate, Map([]))
    .map(expr => expr.evaluate([], span, 0))

  let operands = self.operands()
  ignore(self.expect(Semicolon, "';'"))
  validate_gate_arity(gate, operands.length(), span)
  let width = broadcast_width(operands, span)
  for i in 0..<width {
    let indices = operands.map(operand => operand.at(i))
    validate_distinct(indices, span)
    self.expand_gate(instructions, gate, arguments, indices.map(qubit), span, 0)
  }
}

///|
/// Recursively expands a gate definition into circuit instructions.
fn Parser::expand_gate(
  self : Parser,
  instructions : Array[@circuit.Instruction[@circuit.Qubit]],
  gate : GateDefinition,
  arguments : Array[Double],
  qubits : Array[@circuit.Qubit],
  span : Span,
  depth : Int32,
) -> Unit raise Qasm2Error {
  guard depth < 256 else {
    raise span.error("gate expansion is too deeply nested")
  }
  match gate.body {
    Standard(make) =>
      self.emit(
        instructions,
        Gate(@gate.Gate::standard(make(arguments))),
        qubits,
        span,
      )
    Defined(body) => {
      // An empty gate still consumes expansion budget, including when nested.
      if body.is_empty() {
        self.reserve(span)
      }
      for call in body {
        match call {
          Barrier(wires) =>
            self.emit(instructions, Barrier, wires.map(i => qubits[i]), span)
          Apply(child, params, wires) =>
            self.expand_gate(
              instructions,
              child,
              params.map(e => e.evaluate(arguments, span, 0)),
              wires.map(i => qubits[i]),
              span,
              depth + 1,
            )
        }
      }
    }
    Undefined(name) =>
      self.emit(
        instructions,
        Opaque(name, ReadOnlyArray::from_array(arguments)),
        qubits,
        span,
      )
  }
}

///|
fn Parser::expression(
  self : Parser,
  params : Map[String, Int32],
  min_binding : Int32,
  depth : Int32,
) -> Expr raise Qasm2Error {
  let token = self.lexer.next()
  guard depth < 256 else {
    raise token.span.error("parameter expression is too deeply nested")
  }

  let mut left = match token.kind {
    Integer | Real => {
      let value = @string.parse_double(self.text(token)) catch {
        _ => raise token.span.error("invalid numeric literal")
      }
      Constant(finite(value, token.span))
    }
    Pi => Constant(@math.PI)
    Identifier => {
      let name = self.text(token).to_owned()
      guard params.get(name) is Some(index) else {
        raise token.span.error("'\{name}' is not a formal parameter")
      }
      Parameter(index)
    }
    Minus => {
      let operand = self.expression(params, 5, depth + 1)
      unary_expression(Minus, operand, token.span)
    }
    LeftParen => {
      let expr = self.expression(params, 0, depth + 1)
      ignore(self.expect(RightParen, "')'"))
      expr
    }
    Sin | Cos | Tan | Exp | Ln | Sqrt => {
      ignore(self.expect(LeftParen, "'('"))
      let operand = self.expression(params, 0, depth + 1)
      ignore(self.expect(RightParen, "')'"))
      unary_expression(token.kind, operand, token.span)
    }
    _ => raise token.span.error("expected a parameter expression")
  }
  while true {
    let operator = self.lexer.peek()
    let (left_binding, right_binding) = match operator.kind {
      Plus | Minus => (1, 2)
      Star | Slash => (3, 4)
      Caret => (6, 6)
      _ => break
    }
    if left_binding < min_binding {
      break
    }
    ignore(self.lexer.next())
    let right = self.expression(params, right_binding, depth + 1)
    left = match (left, right) {
      (Constant(a), Constant(b)) =>
        Constant(apply_binary(operator.kind, a, b, operator.span))
      _ => Binary(operator.kind, left, right)
    }
  }
  left
}
