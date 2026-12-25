///|
test "constant arithmetic supplies register widths and indices" {
  let source =
    #|const int n = pow(0b10, 0o3) - 0x5;
    #|const int i = int(floor(sqrt(4.0)));
    #|qubit[n] q;
    #|reset q[i];
  let circuit = @qasm3.loads(source)
  assert_eq(circuit.qids().length(), 3)
  assert_eq(circuit.instructions().next().unwrap().targets()[0].id(), 2U)
}

///|
test "bit strings keep leading zeroes through rotation, shifts and casts" {
  let source =
    #|const bit[4] mask = rotl("01_01", 1);
    #|const int[4] signed = int[4](mask);
    #|const bool use_first = signed == -6 && bool(mask[1]);
    #|qubit[popcount(~mask)] q;
    #|if (use_first && ((mask >> 1) ^ "0001") == "0100") reset q[0];
    #|else reset q[1];
  let circuit = @qasm3.loads(source)
  assert_eq(circuit.qids().length(), 2)
  assert_eq(circuit.instructions().next().unwrap().targets()[0].id(), 0U)
}

///|
test "constant initializers reject runtime and symbolic values" {
  for
    source in [
      "input float theta; const float a = theta;", "bit c; const bool b = bool(c);",
      "for int i in [0:1] { const int n = i; }",
    ] {
    ignore(load_error(source))
  }
}

///|
test "folding a constant in a condition keeps measurement checks at runtime" {
  let source =
    #|const bool enabled = 9007199254740993dt > 9007199254740992dt;
    #|qubit q;
    #|bit flag = measure q;
    #|if (enabled && flag) reset q;
  let ops = @qasm3.loads(source).instructions().collect()
  assert_true(ops is [_, op] && op.operation() is ControlFlow(IfElse(_)))
}

///|
test "subroutine results compose in expressions without executing skipped calls" {
  let source =
    #|def next(int i) -> int { return i + 1; }
    #|def skipped(qubit q) -> bool { reset q; return false; }
    #|qubit[3] q;
    #|if (true || skipped(q[0])) reset q[next(0) + next(0)];
  let ops = @qasm3.loads(source).instructions().collect()
  assert_eq(ops.map(op => op.targets()[0].id()), [2U])
}

///|
test "sizeof accepts a fixed array dimension in a constant expression" {
  let source =
    #|def width(readonly array[int, 2, 3] a) -> uint {
    #|  const uint n = sizeof(a, 1);
    #|  return n;
    #|}
    #|array[int, 2, 3] a;
    #|qubit[sizeof(a[0]) + 1] q;
    #|reset q[width(a)];
  let circuit = @qasm3.loads(source)
  assert_eq(circuit.qids().length(), 4)
  assert_eq(circuit.instructions().next().unwrap().targets()[0].id(), 3U)
}

///|
test "a slice of an index set writes through in the selected order" {
  let source =
    #|array[int, 4] a = {0, 1, 2, 3};
    #|a[{3, 0, 2}][0:1] = a[2:3];
    #|qubit[4] q;
    #|reset q[a[3]];
    #|reset q[a[0]];
  let ops = @qasm3.loads(source).instructions().collect()
  assert_eq(ops.map(op => op.targets()[0].id()), [2U, 3U])
}
