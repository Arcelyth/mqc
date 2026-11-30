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
  /// Remaining wires.
  mut remaining : Int32
}

///|
#derive(Eq)
priv enum RegisterKind {
  Quantum
  Classical
}

///|
priv struct Register {
  name : String
  kind : RegisterKind
  start : Int32
  size : Int32
}

///|
priv enum Symbol {
  WireRegister(Register)
  Gate(GateDefinition)
}

///|
priv struct Operand {
  register : Register
  index : Int32?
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
        ignore(self.operands())
        ignore(self.expect(Semicolon, "';'"))
      }
      If => self.if_statement(token.span)
      _ => self.quantum_operation(token, self.instructions)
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
  // TODO
  panic()
}

///|
/// Parses a quantum operation.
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
) -> Unit raise Qasm2Error {
  // TODO
  panic()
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
  // TODO
  panic()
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
      ignore(self.formal_operands(qubits))
      ignore(self.expect(Semicolon, "';'"))
      continue
    }
    let gate = self.resolve_gate(token)
    let arguments = self.arguments(token, gate, params)
    let operands = self.formal_operands(qubits)
    ignore(self.expect(Semicolon, "';'"))
    validate_gate_arity(gate, operands.length(), token.span)
    validate_distinct(operands, token.span)
    body.push({ gate, arguments, operands, })
  }
  body
}

///|
fn Parser::expression(
  self : Parser,
  params : Map[String, Int32],
  min_binding : Int32,
  depth : Int32,
) -> Expr raise Qasm2Error {
  // TODO
  panic()
}
