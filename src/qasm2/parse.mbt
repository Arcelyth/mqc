///|
/// Parse OpenQASM 2.0 into an executable MQC circuit. Named registers retain
/// their declaration order. Measurements use keys such as `c[0]`.
///
/// `qelib1.inc` is built in. The resolver supplies source for other includes.
/// Barriers retain their operands. Invoking an opaque gate is an error.
/// `max_wires` bounds the total declared bits and qubits.
/// `max_instructions` bounds the number of operations after expanding
/// broadcasts and gate bodies, including applications of empty gates.
pub fn loads(
  source : String,
  resolve_include? : (String) -> String?,
  max_wires~ : Int32 = 100_000,
  max_instructions~ : Int32 = 100_000,
) -> @circuit.Circuit[@circuit.Qubit] raise Qasm2Error {
  Parser::new(source, resolve_include?, max_wires~, max_instructions~).parse()
}
