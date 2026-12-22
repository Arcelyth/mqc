///|
test "register widths use sized constants and preserve length-one arrays" {
  let source =
    #|const uint[3] n = 4;
    #|qubit[n - 1] q;
    #|array[bit, n / 4] out;
    #|for uint[2] i in [0:2] reset q[i];
  let circuit = @qasm3.loads(source)
  assert_eq(circuit.qids().length(), 3)
  assert_eq(circuit.cregs().iter().next().unwrap().1.length(), 1)
  assert_eq(circuit.length(), 3)
}

///|
test "invalid widths and array dimensions point to the size expression" {
  for
    (source, column) in [
      ("qubit[0] q;", 7),
      ("input angle[-1] theta;", 13),
      ("array[int, 2, 0] a;", 15),
    ] {
    let error = load_error(source)
    assert_eq(error.column, column)
    assert_true(error.message.contains("positive"))
  }
}

///|
test "invalid element types fail during type resolution" {
  assert_true(load_error("complex[int] x;").message.contains("float"))
  assert_true(
    load_error("array[stretch, 2] a;").message.contains("element type"),
  )
}

///|
test "integer widths bound constant initializers and loop values" {
  ignore(@qasm3.loads("const int[3] lo = -4; const uint[3] hi = 7;"))
  for source in ["const int[3] x = -5;", "const uint[3] x = 8;"] {
    assert_true(load_error(source).message.contains("does not fit"))
  }
  for source in ["for int[3] i in [0:4] {}", "for uint[3] i in {1,-1} {}"] {
    assert_true(load_error(source).message.contains("loop variable type"))
  }
}
