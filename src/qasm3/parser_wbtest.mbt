///|
fn reject(source : String) -> Diagnostic raise {
  try {
    ignore(parse(source))
    fail("unexpectedly accepted \{source}")
  } catch {
    Syntax(d) => d
    e => raise e
  }
}

///|
test "diagnostic offsets with CRLF and supplementary letters" {
  let d = reject("bit b;\r\n𝛼 = ;")
  assert_eq(d.line, 2)
  assert_eq(d.column, 6)
  assert_eq(d.start, 13)
  assert_eq(d.end, 14)
  assert_eq(d.message, "expected expression")
  let bad = reject("x q;\n?")
  assert_eq(bad.line, 2)
  assert_eq(bad.column, 1)
}

///|
test "reject malformed statements" {
  for
    s in [
      "OPENQASM 3.1; OPENQASM 3.1;", "x q[1:2:];", "if (true) {", "for int i in [5] {}",
      "switch(x){case 1 x q;}", "f()[0]=1;", "measure q -> $2;", "gate g() {}", "inv @ h;",
      "q[1,2] r;", "ctrl() @ x q;", "const int k;", "array[int,2] a = {};", "return 1 + measure q;",
      "extern f(qubit);", "delay q;", "@foo\n{}", "pragma\n",
    ] {
    ignore(reject(s))
  }
}

///|
test "empty program and nesting limit" {
  assert_eq(parse("").span.limit, 0)
  let s = "(".repeat(350) + "1" + ")".repeat(350) + ";"
  assert_eq(reject(s).message, "syntax nesting limit exceeded")
}

///|
test "Bell circuit, version and spans" {
  let p = parse(
    "OPENQASM 3.1; include \"stdgates.inc\"; qubit[2] q; h q[0]; cx q[0], q[1]; bit[2] c = measure q;",
  )
  guard p.version is Some(v) else { fail("version") }
  assert_true(v.value is "3.1")
  assert_true(p.text(v.span) is "OPENQASM 3.1;")
  assert_eq(p.statements.length(), 5)
  guard p.statements[4].value is ClassicalDecl(ty, name, Some(init)) else {
    fail("declaration")
  }
  assert_true(ty.value is Bit(Some(_)))
  assert_true(name.value is "c")
  guard init.value is Value(v) else { fail("initializer") }
  assert_true(v.value is Measure(_))
  assert_true(p.text(v.span) is "measure q")
  let mut prev = 0
  for stmt in p.statements {
    let s = stmt.span
    assert_true(s.first >= prev && s.limit > s.first)
    assert_eq(s.start, p.tokens[s.first].start)
    assert_eq(s.end, p.tokens[s.limit - 1].end)
    prev = s.limit
  }
}

///|
test "Pratt precedence and associativity" {
  let p = parse(
    "-2**3**4 + x*y - z; a || b && c | d ^ e & f == g < h << i + j * k;",
  )
  guard p.statements[0].value is Expression(e) else { fail("expression") }
  guard e.value is Binary(op, add, _) else { fail("subtraction") }
  assert_true(op.value == Sub)
  guard add.value is Binary(_, neg, prod) else { fail("addition") }
  assert_true(p.text(prod.span) is "x*y")
  guard neg.value is Unary(_, power) else { fail("unary") }
  guard power.value is Binary(pow, _, rhs) else { fail("power") }
  assert_true(pow.value == Pow)
  assert_true(p.text(rhs.span) is "3**4")
  guard p.statements[1].value is Expression(e2) else { fail("expression") }
  let mut b = e2
  let ops : Array[BinaryOp] = [
    LogicalOr,
    LogicalAnd,
    BitOr,
    BitXor,
    BitAnd,
    Equal,
    Less,
    ShiftLeft,
    Add,
    Mul,
  ]
  for expected in ops {
    guard b.value is Binary(actual, _, r) else { fail("binary op") }
    assert_true(actual.value == expected)
    b = r
  }
}

///|
test "calls, phase, durations and modifiers" {
  let p = parse(
    "f(x); f(x) q; f(x)[0]; f(x)[2 ns] q; gphase(pi); ctrl(2) @ inv @ pow(3) @ x a,b,c;",
  )
  let xs = p.statements
  guard xs[0].value is Expression(fncall) else { fail("function") }
  assert_true(fncall.value is Call(_, _))
  assert_true(xs[1].value is GateCall(_))
  guard xs[2].value is Expression(idx) else { fail("index") }
  assert_true(idx.value is Index(_, _))
  guard xs[3].value is GateCall(g) && g.duration is Some(d) else {
    fail("duration")
  }
  assert_true(p.text(d.span) is "2 ns")
  guard xs[4].value is GateCall(phase) else { fail("gphase") }
  assert_true(phase.operands.is_empty())
  guard xs[5].value is GateCall(m) else { fail("modified gate") }
  assert_true(m.modifiers[0].value is Control(Some(_)))
  assert_true(m.modifiers[1].value is Inverse)
  assert_true(m.modifiers[2].value is Power(_))
}

///|
test "declarations, slicing and assignment" {
  let p = parse(
    (
      #|array[int[16],2,2] a = {{1,2},{3,4},};
      #|a[0][1] += int[16](4.2);
      #|let b = a[0:2:8] ++ a[{1,3}] ++ a[:];
      #|const complex[float[64]] z = 2 im;
      #|input angle[32] θ; output bit[2] out;
      #|qreg q[2]; creg c[2]; measure q -> c;
    ),
  )
  guard p.statements[0].value is ClassicalDecl(ty, _, Some(init)) else {
    fail("array")
  }
  assert_true(ty.value is ArrayType(_, [_, _]))
  assert_true(init.value is ArrayLiteral([_, _]))
  guard p.statements[1].value is Assignment(dest, op, rhs) else {
    fail("assignment")
  }
  assert_true(op.value == Add)
  assert_true(p.text(dest.value.indices[0].span) is "[0]")
  assert_true(p.text(dest.value.indices[1].span) is "[1]")
  guard rhs.value is Expression(cast) else { fail("rhs") }
  assert_true(cast.value is Cast(_, _))
  guard p.statements[2].value is Alias(_, parts) else { fail("alias") }
  guard parts[0].value is Index(_, idx) && idx.value is Items([Range(r)]) else {
    fail("range")
  }
  guard r.value.step is Some(step) && r.value.stop is Some(stop) else {
    fail("bounds")
  }
  assert_true(p.text(step.span) is "2")
  assert_true(p.text(stop.span) is "8")
  assert_true(p.statements[8].value is Measure(_, Some(_)))
}

///|
test "definitions, calibration and timing" {
  let p = parse(
    (
      #|gate pair(a) q,r { rx(a) q; cx q,r; }
      #|extern calc(readonly array[int, #dim=2], creg[8]) -> float;
      #|def f(qubit q, mutable array[bit, 4] a) -> bit { return measure q; }
      #|duration d = durationof({ x $0; });
      #|box[2*d] { delay[d] $1; barrier; reset $0; }
      #|defcalgrammar "openpulse";
      #|defcal rx(pi/2, angle[32] theta) $0 { play { pulse } }
      #|cal {}
    ),
  )
  guard p.statements[0].value is GateDef(g) else { fail("gate") }
  assert_eq(g.qubits.length(), 2)
  guard p.statements[1].value is Extern(_, types, Some(_)) else {
    fail("extern")
  }
  assert_true(types[0].value is ArrayReference(ReadOnly, _, Rank(_)))
  guard p.statements[2].value is Def(f) else { fail("subroutine") }
  assert_true(
    f.parameters[1].value.ty.value is ArrayReference(Mutable, _, Sizes(_)),
  )
  guard p.statements[3].value is ClassicalDecl(_, _, Some(i)) &&
    i.value is Value(v) &&
    v.value is Expression(e) else {
    fail("initializer")
  }
  assert_true(e.value is DurationOf(_))
  guard p.statements[6].value is Defcal(c) else { fail("defcal") }
  assert_true(c.parameters[0].value is Fixed(_))
  assert_true(c.parameters[1].value is Formal(_))
  assert_true(c.body.value is " play { pulse } ")
  guard p.statements[7].value is Cal(empty) else { fail("cal") }
  assert_eq(empty.span.start, empty.span.end)
}

///|
test "control flow, annotations and nearest else" {
  let p = parse(
    (
      #|#pragma backend target
      #|@one
      #|@two payload
      #|for int i in [0:2:8] {
      #|  switch (i) { case 0,2 { continue; } default { break; } }
      #|}
      #|while (a) if (b) if (c) end; else reset $0;
      #|for uint j in {1,2,3} x q[j];
      #|for int k in arr { k; }
    ),
  )
  let xs = p.statements
  assert_true(xs[0].value is Pragma(_))
  guard xs[1].value is Annotated(ann, loop_stmt) else { fail("annotations") }
  assert_eq(ann.length(), 2)
  guard loop_stmt.value is For(_, _, domain, body) && body.value is Scope([sw]) else {
    fail("loop")
  }
  assert_true(domain.value is Range(_))
  guard sw.value is Switch(_, arms) else { fail("switch") }
  assert_true(arms[0].value is Case([_, _], _))
  assert_true(arms[1].value is Default(_))
  guard xs[2].value is While(_, outer) && outer.value is If(_, inner, None) else {
    fail("outer if")
  }
  assert_true(inner.value is If(_, _, Some(_)))
}

///|
test "every assignment operator retains its spelling and span" {
  let ops : Array[AssignOp] = [
    Assign,
    Add,
    Sub,
    Mul,
    Div,
    Mod,
    Pow,
    BitAnd,
    BitOr,
    BitXor,
    BitNot,
    ShiftLeft,
    ShiftRight,
  ]
  for
    i, s in [
      "=", "+=", "-=", "*=", "/=", "%=", "**=", "&=", "|=", "^=", "~=", "<<=", ">>=",
    ] {
    let p = parse("α \{s} 2;")
    guard p.statements[0].value is Assignment(_, op, _) else {
      fail("assignment")
    }
    assert_true(op.value == ops[i])
    assert_eq(p.text(op.span).to_owned(), s)
  }
}

///|
test "every binary operator maps to its enum" {
  let ops : Array[BinaryOp] = [
    Add,
    Sub,
    Mul,
    Div,
    Mod,
    Pow,
    Equal,
    NotEqual,
    Less,
    Greater,
    LessEqual,
    GreaterEqual,
    BitAnd,
    BitOr,
    BitXor,
    LogicalAnd,
    LogicalOr,
    ShiftLeft,
    ShiftRight,
  ]
  for
    i, s in [
      "+", "-", "*", "/", "%", "**", "==", "!=", "<", ">", "<=", ">=", "&", "|",
      "^", "&&", "||", "<<", ">>",
    ] {
    let p = parse("1 \{s} 2;")
    guard p.statements[0].value is Expression(e) && e.value is Binary(op, _, _) else {
      fail("binary")
    }
    assert_true(op.value == ops[i])
    assert_eq(p.text(op.span).to_owned(), s)
  }
}

///|
test "optional version and absent bounds" {
  let p = parse("a[:]; a[::3]; a[1:];")
  assert_true(p.version is None)
  for i, s in p.statements {
    guard s.value is Expression(e) &&
      e.value is Index(_, idx) &&
      idx.value is Items([Range(r)]) else {
      fail("slice")
    }
    assert_true(r.value.step is None)
    assert_true((r.value.start is Some(_)) == (i == 2))
    assert_true((r.value.stop is Some(_)) == (i == 1))
  }
}
