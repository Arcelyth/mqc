///|
/// Parse OpenQASM 2.0 into an executable MQC circuit. Registers are flattened
/// in declaration order. Measurements use keys such as `c[0]`.
///
/// `qelib1.inc` is built in. The resolver supplies source for other includes.
/// Barriers are checked and omitted. Invoking an opaque gate is an error.
/// `max_wires` bounds the total declared bits and qubits. 
/// `max_instructions` bounds the number of operations after expanding 
/// broadcasts and gate bodies, including applications of empty gates.
pub fn loads(
  source : String,
  resolve_include? : (String) -> String?,
  max_wires~ : Int32 = 100_000,
  max_instructions~ : Int32 = 100_000,
) -> @circuit.Circuit[@circuit.Qubit] raise Qasm2Error {
  let lexer = Lexer::new(source)
  let parser = {
    lexer,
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
  let start = lexer.peek().span
  guard max_wires >= 0 && max_instructions >= 0 else {
    raise start.error("parser limits must be nonnegative")
  }
  ignore(parser.expect(OpenQasm, "'OPENQASM'"))
  let version = parser.expect(Real, "version 2.0")
  guard parser.text(version) == "2.0" else {
    raise version.span.error("only OpenQASM version 2.0 is supported")
  }
  ignore(parser.expect(Semicolon, "';'"))
  let first_statement = lexer.peek()
  guard first_statement.kind != Eof else {
    raise first_statement.span.error(
      "expected a statement after the version header",
    )
  }

  parser.program()
  let qubits = Array::makei(parser.num_qubits, qubit)
  let clbits = Array::makei(parser.num_clbits, clbit)
  try {
    let circuit = @circuit.Circuit::new(qubits, clbits~)
    circuit.extend_ops(parser.instructions)
    circuit
  } catch {
    error => raise start.error(@debug.to_string(error))
  }
}
