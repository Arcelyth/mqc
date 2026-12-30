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

///|
test "unsigned arithmetic keeps the wider width for the next bitwise operation" {
  let source =
    #|const uint[3] a = 2;
    #|const uint[4] b = 4;
    #|qubit[~(a + b)] q;
  assert_eq(@qasm3.loads(source).qids().length(), 9)
}

///|
test "float arithmetic rounds at the result precision" {
  let source =
    #|const float[32] a = 16777216.0;
    #|const float[32] b = 1.0;
    #|qubit[int((a + b) - a) + 1] q;
  assert_eq(@qasm3.loads(source).qids().length(), 1)
}

///|
test "short circuit checks operand types without evaluating division" {
  ignore(@qasm3.loads("const bool b = true || (1 / 0 == 0);"))
  let error = load_error("const bool b = false && (1ns + 1 == 2ns);")
  assert_true(error.message.contains("incompatible operands for arithmetic"))
}

///|
test "operators reject invalid types at the operator" {
  for
    (expr, message) in [
      ("~true", "unary operator"),
      ("1ns == 1", "comparison"),
      ("\"10\" & \"1\"", "matching types and widths"),
      ("int[2](\"101\")", "invalid cast"),
      ("\"10\"[false]", "integer index"),
    ] {
    assert_true(
      load_error("const bool b = " + expr + ";").message.contains(message),
    )
  }
}

///|
test "compound assignment validates the operation before circuit generation" {
  let error = load_error("bit[3] b; b ^= \"01\";")
  assert_true(error.message.contains("matching types and widths"))
}

///|
test "type widths reject subroutine calls before executing them" {
  let source =
    #|def width() -> int { reset $0; return 2; }
    #|qubit[width()] q;
  let error = load_error(source, max_instructions=0)
  assert_eq(error.message, "subroutine call is not allowed here")
}

///|
test "a value must be returned on every path" {
  for
    body in [
      "if (x > 0) return x;", "switch (x) { case 0 { return 0; } }", "while (x > 0) { return x; }",
      "for int i in [1:0] { return i; }", "for int i in [0:2] { if (x == i) break; return i; }",
    ] {
    let error = load_error("def f(int x) -> int {" + body + "}")
    assert_eq(error.message, "missing subroutine return value")
  }
}

///|
test "an uncalled subroutine still checks both return types" {
  let source = "def f(bool b) -> int { if (b) return 1; else return 1.5; }"
  assert_eq(load_error(source).message, "incompatible subroutine return type")
}

///|
test "local declarations and assignments are checked before a subroutine is called" {
  for
    (source, message) in [
      ("def f() { bool x = 1ns; }", "initializer type"),
      ("def f() { bool x; x = 1ns; }", "assignment types"),
      ("def f() { const int x = 1; x += 1; }", "mutable local variable"),
      ("def f() { for int i in [0:1] i = 0; }", "mutable local variable"),
    ] {
    assert_true(load_error(source).message.contains(message))
  }
}

///|
test "array loop domains require one dimension and a compatible element type" {
  let matrix = "def f(readonly array[int, 2, 3] a) { for int i in a {} }"
  let narrow = "array[float[64], 1] a = {1.0}; for float[32] x in a {}"
  assert_true(load_error(matrix).message.contains("one-dimensional array"))
  assert_true(load_error(narrow).message.contains("cannot be promoted"))
}

///|
test "explicit sets reject incompatible elements before a subroutine is called" {
  let source = "def f() { for bool flag in {true, 1} {} }"
  assert_true(
    load_error(source).message.contains("set element cannot be promoted"),
  )
}

///|
test "bit loops require a scalar bit variable and a classical collection" {
  for
    (source, message) in [
      ("bit[2] c; for int i in c {}", "bit loop variable"),
      ("bit[2] c; for bit b in c[0] {}", "bit register"),
      ("qubit[2] q; for bit b in q {}", "bit operand"),
    ] {
    assert_true(load_error(source).message.contains(message))
  }
}

///|
test "constant type errors are reported even in uncalled subroutines" {
  for
    (declaration, message) in [
      ("const complex[float[16]] z = 1im;", "floating-point precision"),
      ("const int[4] x = int[4](7) + int[4](1);", "does not fit"),
      ("const bool b = 1im < 2im;", "comparison"),
      ("const int n = mod(1im, 2im);", "invalid arguments"),
    ] {
    assert_true(
      load_error("def f() { " + declaration + " }").message.contains(message),
    )
  }
}
