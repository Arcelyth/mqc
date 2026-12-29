///|
/// Parse OpenQASM 2.0 into an MQC circuit. Named registers retain
/// their declaration order. Measurements use keys such as `c[0]`.
///
/// `qelib1.inc` is built in. Other includes search `include_path` in order.
/// Barriers retain their operands. Opaque calls retain their name and arguments.
/// `max_wires` bounds the total declared bits and qubits.
/// `max_instructions` bounds the number of operations after expanding
/// broadcasts and gate bodies, including applications of empty gates.
pub fn loads(
  source : String,
  include_path~ : ArrayView[String] = [],
  max_wires~ : Int32 = 100_000,
  max_instructions~ : Int32 = 100_000,
) -> @circuit.Circuit[@circuit.Qubit] raise Qasm2Error {
  Parser::new(source, include_path~, max_wires~, max_instructions~).parse()
}
