///|
test "loads preserves declared wire order and measurement destinations" {
  let source =
    #|OPENQASM 3.1;
    #|include "stdgates.inc";
    #|qubit spare;
    #|qubit[2] q;
    #|bit unused;
    #|h q[0];
    #|cx q[0], q[1];
    #|barrier q;
    #|bit[2] c = measure q;
  let circuit = @qasm3.loads(source)
  let instructions = circuit.instructions().collect()
  assert_eq(circuit.qids().map(q => q.id()), [0U, 1U, 2U])
  assert_eq(circuit.clbits().map(c => c.id()), [0U, 1U, 2U])
  assert_eq(instructions.map(op => op.operation().name()), [
    "h", "cx", "barrier", "Measure", "Measure",
  ])
  assert_eq(instructions.map(op => op.targets().map(q => q.id())), [
    [1U],
    [1U, 2U],
    [1U, 2U],
    [1U],
    [2U],
  ])
  assert_eq(
    instructions.map(op => op.clbits().iter().map(c => c.id()).collect()),
    [[], [], [], [1U], [2U]],
  )
}

///|
test "loads broadcasts a negatively controlled inverse of a custom gate" {
  let source =
    #|OPENQASM 3.0;
    #|include "stdgates.inc";
    #|const int n = 5 / 2;
    #|qubit control;
    #|qubit[n] q;
    #|gate pair(theta) target { rx(theta) target; h target; }
    #|h q;
    #|negctrl @ inv @ pair(pi) control, q;
    #|bit[n] out = measure q;
  let program = @qasm3.parse(source)
  let circuit = program.to_circuit()
  let result = @simulator.StateVectorSimulator::new(seed=3UL).run(
    circuit,
    repetitions=8,
  )
  assert_eq(result.records.to_array(), Array::make(16, 1))
}

///|
test "loads branches on measurements and records the result of reset" {
  let source =
    #|include "stdgates.inc";
    #|qreg q[2];
    #|creg c[2];
    #|if (!c[1]) x q[1];
    #|measure q -> c;
    #|if (c == 1) x q[1]; else { x q[0]; reset q[1]; }
    #|bit flag = measure q[0];
    #|c[1] = measure q[1];
  let circuit = @qasm3.loads(source)
  let result = @simulator.StateVectorSimulator::new(seed=3UL).run(circuit)
  assert_eq(result.records_for("flag"), [[[1]]])
  assert_eq(result.records_for("c[1]"), [[[1], [0]]])
}

///|
fn load_error(
  source : String,
  max_wires~ : Int32 = 100_000,
  max_instructions~ : Int32 = 100_000,
) -> @qasm3.Diagnostic raise {
  try {
    ignore(@qasm3.loads(source, max_wires~, max_instructions~))
    fail("expected QASM3 import to fail")
  } catch {
    @qasm3.CircuitImportError::InvalidProgram(diagnostic) => diagnostic
    error => raise error
  }
}

///|
test "loads reports source locations for invalid gate names and arguments" {
  let gate = load_error("qubit q;\nx q;")
  assert_eq((gate.line, gate.column), (2, 1))
  assert_eq(gate.message, "unknown gate 'x'")
  let angle = load_error("qubit q;\nU(pi/0,0,0) q;")
  assert_eq((angle.line, angle.column), (2, 5))
  assert_eq(angle.message, "numeric expression must be finite")
}

///|
test "loads counts broadcast gates in both branches against the same limit" {
  let source =
    #|include "stdgates.inc";
    #|bit flag;
    #|qubit[2] q;
    #|if (flag) { pow(2) @ x q; } else { reset q; }
  ignore(@qasm3.loads(source, max_wires=3, max_instructions=7))
  let wires = load_error(source, max_wires=2)
  assert_true(wires.message.contains("wire limit"))
  let instructions = load_error(source, max_instructions=6)
  assert_eq(instructions.message, "circuit expansion limit exceeded")
}

///|
test "for indices use inclusive ranges, explicit sets and scoped integer values" {
  let source =
    #|include "stdgates.inc";
    #|qubit[3] q;
    #|for int i in [2:-1:0] x q[i];
    #|for uint i in {0,2} x q[i];
    #|for int i in [1:0] x q;
    #|bit[3] c = measure q;
  let circuit = @qasm3.loads(source)
  let sim = @simulator.StateVectorSimulator::new()
  assert_eq(sim.run(circuit).records.to_array(), [0, 1, 0])
  assert_true(load_error("for int i in [0:0:1] {}").message.contains("zero"))
  assert_true(
    load_error("qubit q; for int i in [0:1000000] U(i,0,0) q;").message.contains(
      "limit",
    ),
  )
}

///|
test "nested loops resolve outer indices and keep independent bodies compact" {
  let source =
    #|qubit[2] q;
    #|for int i in [0:1] {
    #|  gphase(i + 1);
    #|  for int j in [0:2] U(i,0,0) q[i];
    #|}
  let circuit = @qasm3.loads(source)
  assert_eq(circuit.global_phase().constant_value(), Some(3.0))
  assert_eq(circuit.length(), 2)
  for i, inst in circuit.instructions() {
    guard inst.operation() is ControlFlow(ForLoop(block)) else {
      fail("expected a counted loop")
    }
    assert_eq(block.count(), 3)
    assert_eq(inst.targets(), [@circuit.QubitId(i.reinterpret_as_uint())])
  }
}

///|
test "loop jumps require an enclosing loop" {
  for source in ["break;", "bit c; if (c) continue;"] {
    assert_true(load_error(source).message.contains("outside a loop"))
  }
}

///|
test "symbolic inputs cannot set wire counts or divide by zero" {
  assert_true(
    load_error("input float n; qubit[n] q;").message.contains(
      "constant integer",
    ),
  )
  assert_true(
    load_error("input float a; gphase(a / 0);").message.contains(
      "division by zero",
    ),
  )
}

///|
test "imported while loops use the default iteration limit" {
  let sim = @simulator.StateVectorSimulator::new()
  let source =
    #|qubit q;
    #|bit c;
    #|while (!c) { c = measure q; }
  let bounded = @qasm3.parse(source).to_circuit()
  let result = Ok(sim.run(bounded)) catch { e => Err(e) }
  assert_true(result is Err(@simulator.StateError::IterationLimit(1024)))
}

///|
test "a delay synchronizes all selected wires in operand order" {
  let source =
    #|qubit[3] q;
    #|let pair = q[{2,0}];
    #|delay[1_000 dt] pair, q[1];
    #|delay[2.5µs];
  let ops = @qasm3.loads(source, max_instructions=2).instructions().collect()
  assert_eq(ops.length(), 2)
  assert_true(ops[0].operation() is Delay(Dt(1000UL)))
  assert_eq(ops[0].targets().map(q => q.id()), [2U, 0U, 1U])
  assert_true(ops[1].operation() is Delay(Us(2.5)))
  assert_eq(ops[1].targets().map(q => q.id()), [0U, 1U, 2U])
}

///|
test "a controlled custom gate maps delay operands to its target wires" {
  let source =
    #|gate wait_pair a,b { delay[3ns] b,a; }
    #|qubit[3] q;
    #|ctrl @ wait_pair q[0], q[1], q[2];
  let op = @qasm3.loads(source).instructions().next().unwrap()
  assert_true(op.operation() is Delay(Ns(3.0)))
  assert_eq(op.targets().map(q => q.id()), [2U, 1U])
}

///|
test "delay requires a duration literal and quantum operands" {
  for
    source in [
      "qubit q; delay[2] q;", "qubit q; delay[-1ns] q;", "bit c; delay[1ns] c;",
      "qubit q; delay[1ns] q,q;",
    ] {
    ignore(load_error(source))
  }
}

///|
test "duration expressions resolve units, ratios and scoped names" {
  let source =
    #|qubit q;
    #|const duration offset = -200ns;
    #|duration d = 1us + offset;
    #|const float scale = 1ms / 500us;
    #|box[scale * d] {
    #|  duration d = (1s - 999ms) / 4;
    #|  delay[d] q;
    #|}
    #|delay[d] q;
  let ops = @qasm3.loads(source).instructions().collect()
  guard ops[0].operation() is ControlFlow(Box(block)) else {
    fail("expected box")
  }
  assert_eq(block.duration(), Some(Ns(1600.0)))
  assert_true(block.body().next().unwrap().operation() is Delay(Ms(0.25)))
  assert_true(ops[1].operation() is Delay(Ns(800.0)))
}

///|
test "tick expressions retain integer precision and resolve loop indices" {
  let source =
    #|qubit q;
    #|duration d = 18446744073709551615dt - 1dt;
    #|delay[0.5 * d] q;
    #|for int i in [1:2] { delay[(10dt * i) / 2] q; }
  let ops = @qasm3.loads(source).instructions().collect()
  assert_true(ops[0].operation() is Delay(Dt(9223372036854775807UL)))
  assert_true(ops[1].operation() is Delay(Dt(5UL)))
  assert_true(ops[2].operation() is Delay(Dt(10UL)))
}

///|
test "invalid duration arithmetic fails during import" {
  for
    expr in [
      "1dt + 1ns", "1ns * 2s", "1s + 2", "1ns / 0", "3dt / 2", "1ns - 2ns", "18446744073709551615dt + 1dt",
    ] {
    ignore(load_error("qubit q; box[" + expr + "] { reset q; }"))
  }
  ignore(load_error("input float n; qubit q; delay[n * 1ns] q;"))
  ignore(load_error("qubit q; box { duration d = 1s; } delay[d] q;"))
}

///|
test "switch reads signed bits in alias order and scopes case declarations" {
  let source =
    #|include "stdgates.inc";
    #|qubit[2] q;
    #|x q[0];
    #|bit[2] c = measure q;
    #|let reversed = c[{1,0}];
    #|const int n = 2;
    #|switch (int[2](reversed)) {
    #|  case -2147483648, -n, -1 { const int n = 1; x q[n]; }
    #|  default { reset q; }
    #|}
    #|switch (n) { case 2 { x q[0]; } }
    #|measure q;
  let circuit = @qasm3.loads(source)
  let result = @simulator.StateVectorSimulator::new().run(circuit)
  assert_eq(result.records.to_array(), [1, 0, 0, 1])
}

///|
test "hardware addresses share one wire across scopes and aliases" {
  let source =
    #|OPENQASM 3.1;
    #|bit flag;
    #|if (flag) { reset $100; }
    #|qubit q;
    #|let pair = q ++ $100;
    #|barrier pair, $0;
  let circuit = @qasm3.loads(source, max_wires=4)
  assert_eq(circuit.qids().map(q => circuit.physical_qubit(q)), [
    Some(100U),
    None,
    Some(0U),
  ])
  let ops = circuit.instructions().collect()
  assert_eq(ops[1].targets().map(q => q.id()), [1U, 0U, 2U])
  assert_true(load_error(source, max_wires=3).message.contains("wire limit"))
}

///|
test "nested subroutine calls bind arguments in the caller's scope" {
  let source =
    #|include "stdgates.inc";
    #|const int offset = 1;
    #|def flip(qubit[2] q, int i) { x q[i + offset]; }
    #|def run(int offset, qubit[2] q) {
    #|  flip(q, offset);
    #|  return;
    #|  reset q;
    #|}
    #|qubit[2] q;
    #|run(0, q);
    #|flip(q, -1);
  let ops = @qasm3.loads(source).instructions().collect()
  assert_eq(ops.map(op => op.operation().name()), ["x", "x"])
  assert_eq(ops.map(op => op.targets()[0].id()), [1U, 0U])
}

///|
test "subroutine arguments must match the declared signature" {
  let source = "def f(qubit q, int n) { reset q; } qubit[2] a; "
  for
    (call, message) in [
      ("f(a[0]);", "expected 2 arguments"),
      ("f(a, 1);", "qubit argument"),
      ("f(a[0], 1.5);", "incompatible subroutine argument"),
    ] {
    assert_true(load_error(source + call).message.contains(message))
  }
}

///|
test "subroutines cannot capture caller locals or call themselves" {
  let capture =
    #|def inner() { reset q; }
    #|def outer(qubit q) { inner(); }
    #|outer($0);
  assert_true(load_error(capture).message.contains("unknown wire"))
  let recursive = "def f() { f(); } f();"
  assert_true(load_error(recursive).message.contains("unknown subroutine"))
}

///|
test "subroutine calls preserve symbolic gate angles and physical targets" {
  let source =
    #|include "stdgates.inc";
    #|input angle theta;
    #|def rotate(angle a, qubit q) { rx(a) q; }
    #|rotate(theta, $7);
  let circuit = @qasm3.loads(source)
  assert_true(circuit.get_parameter("theta") is Some(_))
  assert_eq(circuit.physical_qubit(circuit.qids()[0]), Some(7U))
}

///|
test "empty subroutine calls still consume the expansion budget" {
  let source = "def empty() {} def twice() { empty(); empty(); } twice();"
  let error = load_error(source, max_instructions=2)
  assert_eq(error.message, "circuit expansion limit exceeded")
}

///|
test "returned measurements use the caller's classical destinations" {
  let source =
    #|include "stdgates.inc";
    #|def read(qubit q) -> bit { return measure q; }
    #|def flip_read(qubit q) -> bit { x q; return read(q); }
    #|qubit q;
    #|bit first = flip_read(q);
    #|bit[2] out;
    #|out[1] = flip_read(q);
  let circuit = @qasm3.loads(source)
  let result = @simulator.StateVectorSimulator::new(seed=3UL).run(circuit)
  assert_eq(result.records_for("first"), [[[1]]])
  assert_eq(result.records_for("out[1]"), [[[0]]])
}

///|
test "return values must match the subroutine declaration" {
  for
    (source, message) in [
      ("def f() -> int {}", "missing subroutine return value"),
      ("def f() -> int { return; }", "expected a return value"),
      ("def f() { return 1; }", "void subroutine"),
      (
        "def f() -> int { return 1.5; } f();", "incompatible subroutine return type",
      ),
      (
        "def f(qubit q) -> bit[2] { return measure q; } f($0);", "incompatible subroutine return type",
      ),
    ] {
    assert_true(load_error(source).message.contains(message))
  }
}

///|
test "calls in repeated or skipped conditions cannot emit unconditional gates" {
  let source =
    #|def check(qubit q) -> bool { reset q; return true; }
    #|qubit q;
    #|bit c = measure q;
  for stmt in ["if (c && check(q)) reset q;", "while (check(q) && c) reset q;"] {
    assert_true(
      load_error(source + stmt).message.contains(
        "cannot execute circuit instructions",
      ),
    )
  }
}

///|
test "register measurement returns preserve slice order" {
  let source =
    #|def read(qubit[2] pair) -> bit[2] { return measure pair; }
    #|qubit[3] q;
    #|bit[3] c;
    #|c[0:1] = read(q[2:-1:1]);
  let ops = @qasm3.loads(source).instructions().collect()
  assert_eq(ops.map(op => (op.targets()[0].id(), op.clbits()[0].id())), [
    (2U, 0U),
    (1U, 1U),
  ])
}

///|
test "a conditional return exits only its own call" {
  let source =
    #|def absolute(int x) -> int {
    #|  if (x < 0) { return -x; }
    #|  return x;
    #|}
    #|qubit[3] q;
    #|reset q[absolute(-2)];
    #|reset q[absolute(1)];
  let ops = @qasm3.loads(source).instructions().collect()
  assert_eq(ops.map(op => op.targets()[0].id()), [2U, 1U])
}

///|
test "return exits nested loops after the selected iteration" {
  let source =
    #|def pick(qubit[4] q, int n) -> int {
    #|  for int i in [0:3] {
    #|    if (i == 0) continue;
    #|    reset q[i];
    #|    while (true) {
    #|      if (i == n) return i;
    #|      break;
    #|    }
    #|  }
    #|  return 0;
    #|}
    #|qubit[4] q;
    #|reset q[pick(q, 2)];
  let ops = @qasm3.loads(source).instructions().collect()
  assert_eq(ops.map(op => op.targets()[0].id()), [1U, 2U, 2U])
}

///|
test "switch forwards only the selected measurement return" {
  let source =
    #|def read(qubit[2] q, int n) -> bit {
    #|  switch (n) {
    #|    case 1, 2 { return measure q[1]; }
    #|    default { return measure q[0]; }
    #|  }
    #|}
    #|qubit[2] q;
    #|bit a = read(q, 2);
    #|bit b = read(q, 3);
  let ops = @qasm3.loads(source).instructions().collect()
  assert_eq(ops.map(op => (op.targets()[0].id(), op.clbits()[0].id())), [
    (1U, 0U),
    (0U, 1U),
  ])
}

///|
test "early void return skips the rest of the loop and subroutine" {
  let source =
    #|def stop(qubit q) {
    #|  for int i in [0:1000000] { if (i == 0) return; }
    #|  reset q;
    #|}
    #|qubit q;
    #|stop(q);
  assert_eq(@qasm3.loads(source, max_instructions=3).length(), 0)
}

///|
test "local assignments update while conditions and preserve caller values" {
  let source =
    #|def sum(int n) -> int {
    #|  int total = 0;
    #|  while (n > 0) { total += n; n -= 1; }
    #|  return total;
    #|}
    #|def pick(int n) -> int {
    #|  int result;
    #|  result = sum(n);
    #|  return result + n;
    #|}
    #|qubit[10] q;
    #|reset q[pick(3)];
    #|reset q[pick(1)];
  let ops = @qasm3.loads(source).instructions().collect()
  assert_eq(ops.map(op => op.targets()[0].id()), [9U, 2U])
}

///|
test "loop iterations update the outer variable unless a block shadows it" {
  let source =
    #|def pick() -> int {
    #|  int x = 0;
    #|  for int i in [0:2] {
    #|    if (i == 1) { int x = 10; x += i; }
    #|    x += i;
    #|  }
    #|  return x;
    #|}
    #|qubit[4] q;
    #|reset q[pick()];
  let ops = @qasm3.loads(source).instructions().collect()
  assert_eq(ops[0].targets()[0].id(), 3U)
}

///|
test "indexed assignment preserves the other bits of a local integer" {
  let source =
    #|def pick() -> uint[3] {
    #|  uint[3] x = 1;
    #|  x[-1] = bit(true);
    #|  return x;
    #|}
    #|qubit[6] q;
    #|reset q[pick()];
  let ops = @qasm3.loads(source).instructions().collect()
  assert_eq(ops[0].targets()[0].id(), 5U)
}

///|
test "local reads require initialization" {
  for
    source in [
      "def f() -> int { int x; return x; } f();", "def f() { int x; x += 1; } f();",
    ] {
    assert_true(load_error(source).message.contains("uninitialized"))
  }
}

///|
test "local assignments in a while loop consume the expansion budget" {
  let error = load_error(
    "def f() { int x = 0; while (x < 10) x += 1; } f();",
    max_instructions=5,
  )
  assert_eq(error.message, "circuit expansion limit exceeded")
}

///|
test "array parameters share selected cells through nested calls" {
  let source =
    #|def increment(mutable array[int, #dim=1] row) {
    #|  for int i in [0:sizeof(row)-1] row[i] += 1;
    #|}
    #|def update(mutable array[int, 2, 4] a) {
    #|  increment(a[1, 3:-2:0]);
    #|}
    #|def read(readonly array[int, #dim=2] a) -> int {
    #|  return a[-1, 1] + a[1][3];
    #|}
    #|array[int, 2, 4] a = {{0,0,0,0}, {0,1,0,2}};
    #|qubit[6] q;
    #|update(a);
    #|reset q[read(a)];
    #|reset q[a[1,2]];
  let ops = @qasm3.loads(source).instructions().collect()
  assert_eq(ops.map(op => op.targets()[0].id()), [5U, 0U])
}

///|
test "readonly references cannot write or become mutable" {
  let source =
    #|def put(mutable array[int, 2] a) { a[0] = 1; }
    #|array[int, 2] values;
  for body in ["a[0] = 1;", "put(a);"] {
    let program = source +
      "def f(readonly array[int, 2] a) { " +
      body +
      " } f(values);"
    assert_true(load_error(program).message.contains("readonly"))
  }
}

///|
test "array references reject overlapping writes but accept disjoint slices" {
  let source =
    #|def put(mutable array[int, 2] a, mutable array[int, 2] b) {
    #|  a[0] = 1;
    #|  b[0] = 2;
    #|}
    #|array[int, 4] a;
  ignore(@qasm3.loads(source + "put(a[0:1], a[2:3]);"))
  let error = load_error(source + "put(a[0:1], a[1:2]);")
  assert_true(error.message.contains("overlapping"))
}

///|
test "array arguments must match the declared element type and dimensions" {
  for param in ["int, 3", "int, #dim=2", "int[8], 2", "float, 2"] {
    let source = "def f(readonly array[\{param}] a) {} array[int, 2] a; f(a);"
    assert_true(
      load_error(source).message.contains("element type or dimensions"),
    )
  }
}

///|
test "mutable calls in a loop update the array on each iteration" {
  let source =
    #|def increment(mutable array[int, 1] a) { a[0] += 1; }
    #|array[int, 1] a = {0};
    #|for int i in [0:2] increment(a);
    #|qubit[4] q;
    #|reset q[a[0]];
  let ops = @qasm3.loads(source).instructions().collect()
  assert_eq(ops[0].targets()[0].id(), 3U)
}

///|
test "array writes cannot depend on a measurement" {
  let source =
    #|def set(mutable array[int, 1] a) { a[0] = 1; }
    #|array[int, 1] a = {0};
    #|qubit q;
    #|bit c = measure q;
    #|if (c) set(a);
  assert_true(load_error(source).message.contains("runtime control flow"))
}

///|
test "a rank-only reference checks fixed sizes when forwarded" {
  let source =
    #|def read(readonly array[int, 2] a) -> int { return a[0]; }
    #|def forward(readonly array[int, #dim=1] a) -> int { return read(a); }
    #|array[int, 3] a = {1, 2, 3};
    #|forward(a);
  assert_true(load_error(source).message.contains("dimensions"))
}

///|
test "an unrelated array keeps an invariant loop compact" {
  let source =
    #|array[int, 1] values;
    #|qubit q;
    #|for int i in [0:1000000] reset q;
  let circuit = @qasm3.loads(source, max_instructions=5)
  assert_true(
    circuit.instructions().next().unwrap().operation()
    is ControlFlow(ForLoop(_)),
  )
}

///|
test "for loops read a reversed column and an index set in view order" {
  let source =
    #|include "stdgates.inc";
    #|array[float[32], 3, 2] angles = {{0.0, 0.25}, {0.0, 0.5}, {0.0, 0.75}};
    #|qubit q;
    #|for float[64] theta in angles[2:-1:0, 1] rx(theta) q;
    #|for float[64] theta in angles[:, 1][{1, 2, 0}] rx(theta) q;
  let ops = @qasm3.loads(source).instructions().collect()
  let angles = ops.map(inst => {
    guard inst.gate() is Some(Standard(RX(angle))) else { fail("expected RX") }
    angle.to_angle()
  })
  assert_eq(angles, [0.75, 0.5, 0.25, 0.5, 0.75, 0.25])
}

///|
test "array loop variables are local copies and early return stops iteration" {
  let source =
    #|def first(readonly array[int, #dim=1] values) -> int {
    #|  for int i in values { i += 1; return i; }
    #|}
    #|array[int, 2] a;
    #|a[0] = 1;
    #|qubit[3] q;
    #|reset q[first(a)];
    #|reset q[a[0]];
  let ops = @qasm3.loads(source).instructions().collect()
  assert_eq(ops.map(op => op.targets()[0].id()), [2U, 1U])
}

///|
test "explicit sets preserve order and promote values to the loop type" {
  let source =
    #|include "stdgates.inc";
    #|qubit q;
    #|for float theta in {0.25, 1, 0.25, 0.5} rx(theta) q;
  let ops = @qasm3.loads(source).instructions().collect()
  let angles = ops.map(inst => {
    guard inst.gate() is Some(Standard(RX(angle))) else { fail("expected RX") }
    angle.to_angle()
  })
  assert_eq(angles, [0.25, 1.0, 0.25, 0.5])
}

///|
test "boolean set elements control subroutine branches" {
  let source =
    #|def count(bool flag) -> int {
    #|  int n = 0;
    #|  for bool enabled in {flag, false, !flag} {
    #|    if (enabled) n += 1;
    #|  }
    #|  return n;
    #|}
    #|qubit[2] q;
    #|reset q[count(true)];
  let ops = @qasm3.loads(source).instructions().collect()
  assert_eq(ops[0].targets()[0].id(), 1U)
}

///|
test "bit register loops read each measurement at execution time" {
  let source =
    #|include "stdgates.inc";
    #|qubit[3] q;
    #|qubit target;
    #|x q[0];
    #|x q[1];
    #|bit[3] flags = measure q;
    #|for bit flag in flags {
    #|  if (flag) x target;
    #|  measure target;
    #|}
  let circuit = @qasm3.loads(source)
  let result = @simulator.StateVectorSimulator::new().run(circuit)
  assert_eq(result.records.to_array(), [1, 1, 0, 1, 0, 0])
}

///|
test "bit loops preserve the order of slices and concatenated aliases" {
  let source =
    #|include "stdgates.inc";
    #|qubit[3] q;
    #|qubit target;
    #|x q[1];
    #|bit[3] flags = measure q;
    #|let selected = flags[{2, 0}] ++ flags[1];
    #|for bit flag in selected[2:-1:0] {
    #|  if (flag == 1) x target;
    #|  measure target;
    #|}
  let circuit = @qasm3.loads(source)
  let result = @simulator.StateVectorSimulator::new().run(circuit)
  assert_eq(result.records.to_array(), [0, 1, 0, 1, 1, 1])
}
