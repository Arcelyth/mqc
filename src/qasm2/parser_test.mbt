///|
test "Parser parses custom includes and consumes its source once" {
  let source =
    #|OPENQASM 2.0;
    #|include "pair.inc";
    #|qreg q[2];
    #|pair q[1],q[0];
  let parser = @qasm2.Parser::new(source, resolve_include=path => {
    if path == "pair.inc" {
      Some("gate pair a,b { CX a,b; }")
    } else {
      None
    }
  })
  let circuit = parser.parse()
  assert_eq(circuit.length(), 1)
  let instruction = circuit.instructions().next().unwrap()
  assert_eq(instruction.operation().name(), "cx")
  assert_eq(instruction.targets().map(q => q.id()), [1U, 0U])

  let repeated = Ok(parser.parse()) catch { error => Err(error) }
  assert_true(
    repeated
    is Err(@qasm2.Parse(message="expected 'OPENQASM', found end of input", ..)),
  )
}
