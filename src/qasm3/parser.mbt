///|
priv struct Parser {
  source : String
  // Distinguishes source locations across multiple files.
  // For example, main.qasm and custom.inc can both contain an error at character position 67.
  offset : Int32
  ts : Array[Token]
  mut i : Int32
  mut depth : Int32
}

///|
fn Parser::peek(p : Parser) -> TokenKind {
  p.ts[p.i].kind
}

///|
fn Parser::err(p : Parser, msg : String) -> ParseError {
  let t = p.ts[p.i]
  diagnostic(p.source, t.start, t.end, msg)
}

///|
fn Parser::enter(p : Parser) -> Unit raise ParseError {
  if p.depth >= 256 {
    raise p.err("syntax nesting limit exceeded")
  }
  p.depth += 1
}

///|
fn Parser::eat(p : Parser, k : TokenKind) -> Bool {
  if p.peek() == k {
    p.i += 1
    true
  } else {
    false
  }
}

///|
fn Parser::need(p : Parser, k : TokenKind) -> Unit raise ParseError {
  if !p.eat(k) {
    let label = match k {
      LPAREN => "'('"
      RPAREN => "')'"
      LBRACKET => "'['"
      RBRACKET => "']'"
      LBRACE => "'{'"
      RBRACE => "'}'"
      Identifier => "identifier"
      COLON => "':'"
      COMMA => "','"
      SEMICOLON => "';'"
      EQUALS => "'='"
      IN => "'in'"
      AT => "'@'"
      RemainingLineContent => "pragma content"
      StringLiteral => "quoted string"
      VersionSpecifier => "version"
      ARRAY => "'array'"
      _ => "required token"
    }
    raise p.err("expected \{label}")
  }
}

///|
fn Parser::span(p : Parser, a : Int32) -> Span {
  let start = p.ts[a].start
  let end = if p.i == a { start } else { p.ts[p.i - 1].end }
  { start: p.offset + start, end: p.offset + end, first: a, limit: p.i, }
}

///|
fn[T] Parser::mark(p : Parser, a : Int32, value : T) -> Spanned[T] {
  { span: p.span(a), value, }
}

///|
fn Parser::raw(p : Parser) -> StringView {
  let t = p.ts[p.i]
  p.source[t.start:t.end]
}

///|
fn Parser::take(p : Parser) -> Spanned[StringView] {
  let a = p.i
  let s = p.raw()
  p.i += 1
  p.mark(a, s)
}

///|
fn Parser::name(p : Parser) -> Spanned[StringView] raise ParseError {
  if p.peek() != Identifier {
    raise p.err("expected identifier")
  }
  p.take()
}

///|
pub fn parse(source : String) -> Program raise ParseError {
  parse_source(source, 0)
}

///|
/// Leave one offset for the end of each file so an error there
/// cannot point to the first character of the next file.
fn parse_include(
  sources : Array[(Int32, String, String)],
  name : String,
  source : String,
  span : Span,
) -> Program raise BuildError {
  let (base, _, previous) = sources[sources.length() - 1]
  guard previous.length() < 2147483647 - base - source.length() else {
    raise span.build_error("included source is too large")
  }
  let offset = base + previous.length() + 1
  sources.push((offset, name, source))
  parse_source(source, offset) catch {
    Syntax(d) =>
      raise @builder.BuildError::Invalid(
        { start: offset + d.start, end: offset + d.end, },
        d.message,
      )
  }
}

///|
fn parse_source(source : String, offset : Int32) -> Program raise ParseError {
  let ts = lex(source) catch {
    Invalid(at, msg) => raise diagnostic(source, at, at, msg)
  }
  let p : Parser = { source, offset, ts, i: 0, depth: 0, }
  let version = if p.eat(OPENQASM) {
    let v = p.raw()
    p.need(VersionSpecifier)
    p.need(SEMICOLON)
    Some(p.mark(0, v))
  } else {
    None
  }
  let statements = []
  while p.peek() != Eof {
    statements.push(p.statement())
  }
  { source, tokens: ts, version, statements, span: p.span(0), }
}

///|
fn Parser::statement(p : Parser) -> Spanned[Stmt] raise ParseError {
  p.enter()
  let a = p.i
  let result : Stmt = if p.peek() == LBRACE {
    Scope(p.scope().value)
  } else if p.eat(PRAGMA) {
    if p.peek() != RemainingLineContent {
      raise p.err("expected pragma content")
    }
    Pragma(p.take())
  } else {
    let annotations = []
    while p.peek() == AnnotationKeyword {
      let b = p.i
      let name = p.take()
      let payload = if p.peek() == RemainingLineContent {
        Some(p.take())
      } else {
        None
      }
      annotations.push(p.mark(b, Annotation::{ name, payload, }))
    }

    let b = p.i
    let stmt = p.plain()
    if annotations.is_empty() {
      stmt
    } else {
      Annotated(annotations, p.mark(b, stmt))
    }
  }
  p.depth -= 1
  p.mark(a, result)
}

///|
fn Parser::plain(p : Parser) -> Stmt raise ParseError {
  let k = p.peek()
  let result : Stmt = match k {
    IF | WHILE | FOR | SWITCH => return p.control()
    DEF | EXTERN | GATE | DEFCAL => return p.definition()
    GPHASE | CTRL | NEGCTRL | POW | INV => p.modified_gate()
    INCLUDE | DEFCALGRAMMAR => {
      p.i += 1
      if p.peek() != StringLiteral {
        raise p.err("expected quoted string")
      }
      let path = p.take()
      if k == INCLUDE {
        Include(path)
      } else {
        CalibrationGrammar(path)
      }
    }
    CAL => {
      p.i += 1
      return Cal(p.cal_body())
    }
    LET => {
      p.i += 1
      let name = p.name()
      p.need(EQUALS)
      let parts = [p.expr(1)]
      while p.eat(DOUBLE_PLUS) {
        parts.push(p.expr(1))
      }
      Alias(name, parts)
    }
    RETURN => {
      p.i += 1
      Return(if p.peek() == SEMICOLON { None } else { Some(p.value()) })
    }
    BREAK => {
      p.i += 1
      Break
    }
    CONTINUE => {
      p.i += 1
      Continue
    }
    END => {
      p.i += 1
      End
    }
    RESET => {
      p.i += 1
      Reset(p.operand())
    }
    MEASURE => {
      p.i += 1
      let q = p.operand()
      let dest = if p.eat(ARROW) { Some(p.indexed()) } else { None }
      Measure(q, dest)
    }
    DELAY => {
      p.i += 1
      let duration = p.designator()
      Delay(duration, if p.peek() == SEMICOLON { [] } else { p.operands() })
    }
    BARRIER => {
      p.i += 1
      Barrier(if p.peek() == SEMICOLON { [] } else { p.operands() })
    }
    BOX => {
      p.i += 1
      let duration = p.width()
      return Box(duration, p.scope())
    }
    INPUT | OUTPUT | QREG | CREG | QUBIT | CONST | ARRAY => p.declaration()
    _ => if scalar(k) { p.declaration() } else { p.expr_statement() }
  }
  p.need(SEMICOLON)
  result
}

///|
/// Parses a conditional, loop, or switch. An if or loop body may be a single
/// statement or a scope.
///
/// ```qasm
/// if (flag) x q[0];
/// while (flag) { reset q[0]; }
/// for int i in [0:1] h q[i];
/// switch (mode) { case 1 { x q[0]; } default { reset q[0]; } }
/// ```
fn Parser::control(p : Parser) -> Stmt raise ParseError {
  let k = p.peek()
  p.i += 1
  if k == FOR {
    let ty = p.scalar_type()
    let name = p.name()
    p.need(IN)
    let a = p.i
    let iter : Iteration = if p.peek() == LBRACE {
      Set(p.set_items())
    } else if p.eat(LBRACKET) {
      let b = p.i
      let start = if p.peek() == COLON { None } else { Some(p.expr(1)) }
      let bounds = p.range_after(b, start)
      p.need(RBRACKET)
      Range(bounds)
    } else {
      Expression(p.expr(1))
    }
    let domain = p.mark(a, iter)
    return For(ty, name, domain, p.statement())
  }
  p.need(LPAREN)
  let cond = p.expr(1)
  p.need(RPAREN)

  if k == SWITCH {
    p.need(LBRACE)
    let arms = []
    while p.peek() != RBRACE {
      let b = p.i
      let arm : SwitchArm = if p.eat(CASE) {
        let values = p.expressions(LBRACE)
        Case(values, p.scope())
      } else if p.eat(DEFAULT) {
        Default(p.scope())
      } else {
        raise p.err("expected 'case', 'default' or '}'")
      }
      arms.push(p.mark(b, arm))
    }
    p.i += 1
    return Switch(cond, arms)
  }
  // Parsing the body first lets an unbraced else bind to the innermost if.
  let body = p.statement()
  if k == WHILE {
    return While(cond, body)
  }
  let other = if p.eat(ELSE) { Some(p.statement()) } else { None }
  If(cond, body, other)
}

///|
/// Parses a modified gate call or a call to the global-phase gate.
///
/// ```qasm
/// inv @ rx(pi / 2) q[0];
/// ctrl @ x q[0], q[1];
/// gphase(pi / 4);
/// ```
fn Parser::modified_gate(p : Parser) -> Stmt raise ParseError {
  let modifiers = []
  while modifier(p.peek()) {
    let a = p.i
    let k = p.peek()
    p.i += 1
    let v : GateModifier = match k {
      INV => Inverse
      POW => {
        p.need(LPAREN)
        let arg = p.expr(1)
        p.need(RPAREN)
        Power(arg)
      }
      _ => {
        let count = if p.eat(LPAREN) {
          let arg = p.expr(1)
          p.need(RPAREN)
          Some(arg)
        } else {
          None
        }
        if k == CTRL {
          Control(count)
        } else {
          NegativeControl(count)
        }
      }
    }
    p.need(AT)
    modifiers.push(p.mark(a, v))
  }
  let phase = p.peek() == GPHASE
  let name = if phase { p.take() } else { p.name() }
  let arguments = if p.peek() == LPAREN { Some(p.arguments()) } else { None }
  let duration = p.width()
  let operands = if phase && p.peek() == SEMICOLON { [] } else { p.operands() }
  GateCall({ name, arguments, duration, operands, modifiers, })
}

///|
/// Parses one quantum operand.
///
/// ```qasm
/// q
/// q[0]
/// q[1:3]
/// $0
/// ```
fn Parser::operand(p : Parser) -> Spanned[Operand] raise ParseError {
  let a = p.i
  let v : Operand = if p.peek() == HardwareQubit {
    Hardware(p.take().value)
  } else {
    Register(p.indexed().value)
  }
  p.mark(a, v)
}

///|
/// Parses a comma-separated list of quantum operands.
/// For `cx q[0], q[1];`, the operands are `q[0]` and `q[1]`.
fn Parser::operands(p : Parser) -> Array[Spanned[Operand]] raise ParseError {
  let xs = [p.operand()]
  while p.eat(COMMA) && (p.peek() == Identifier || p.peek() == HardwareQubit) {
    xs.push(p.operand())
  }
  xs
}

///|
/// Parses an expression or measurement used as a value.
///
/// For `c = measure q;`, the value is `measure q`.
fn Parser::value(p : Parser) -> Spanned[Value] raise ParseError {
  let a = p.i
  let v : Value = if p.eat(MEASURE) {
    Measure(p.operand())
  } else {
    Expression(p.expr(1))
  }
  p.mark(a, v)
}

///|
fn Parser::indexed(p : Parser) -> Spanned[LValue] raise ParseError {
  let a = p.i
  let name = p.name()
  let indices = []
  while p.peek() == LBRACKET {
    indices.push(p.indices())
  }
  p.mark(a, LValue::{ name, indices, })
}

///|
fn Parser::designator(p : Parser) -> Spanned[Expr] raise ParseError {
  p.need(LBRACKET)
  let e = p.expr(1)
  p.need(RBRACKET)
  e
}

///|
fn Parser::width(p : Parser) -> Spanned[Expr]? raise ParseError {
  if p.peek() == LBRACKET {
    Some(p.designator())
  } else {
    None
  }
}

///|
/// Converts the expression on the left of an assignment into an LValue.
fn Parser::target(
  p : Parser,
  lhs : Spanned[Expr],
) -> Spanned[LValue] raise ParseError {
  let mut x = lhs
  let indices = []
  // Peel off the outermost index first, then restore source order.
  while x.value is Index(base, idx) {
    indices.push(idx)
    x = base
  }
  guard x.value is Identifier(id) else {
    raise p.err("assignment requires an indexed or bare identifier")
  }
  let name : Spanned[StringView] = { value: id, span: x.span, }
  { span: lhs.span, value: { name, indices: indices.rev(), }, }
}

///|
fn Parser::assignment_op(p : Parser) -> Spanned[AssignOp] raise ParseError {
  let t = p.take()
  let value : AssignOp = match t.value {
    "=" => Assign
    "+=" => Add
    "-=" => Sub
    "*=" => Mul
    "/=" => Div
    "%=" => Mod
    "**=" => Pow
    "&=" => BitAnd
    "|=" => BitOr
    "^=" => BitXor
    "~=" => BitNot
    "<<=" => ShiftLeft
    ">>=" => ShiftRight
    _ => raise p.err("expected assignment operator")
  }
  { value, span: t.span, }
}

///|
/// Parses an expression statement, assignment, or gate call.
///
/// ```qasm
/// f(x)[d];
/// a[0] = 1;
/// f(x)[d] q;
/// ```
///
/// The qubit operand in the last line makes `[d]` a gate duration.
fn Parser::expr_statement(p : Parser) -> Stmt raise ParseError {
  let lhs = p.expr(1)
  if p.peek() == EQUALS || p.peek() == CompoundAssignmentOperator {
    let target = p.target(lhs)
    let op = p.assignment_op()
    return Assignment(target, op, p.value())
  }
  if p.peek() != Identifier && p.peek() != HardwareQubit {
    return Expression(lhs)
  }

  let (head, duration) = match lhs.value {
    Index(base, idx) => {
      guard idx.value is Items([Single(e)]) &&
        e.span.limit + 1 == idx.span.limit else {
        raise p.err("gate duration requires a single expression")
      }
      (base, Some(e))
    }
    _ => (lhs, None)
  }
  let (name, arguments) = match head.value {
    Identifier(id) => (Spanned::{ value: id, span: head.span, }, None)
    Call(n, args) => (n, Some(args))
    _ => raise p.err("expected ';' after expression")
  }
  GateCall({ name, arguments, duration, operands: p.operands(), modifiers: [], })
}

///|
fn scalar(k : TokenKind) -> Bool {
  match k {
    BIT | INT | UINT | FLOAT | ANGLE | BOOL | DURATION | STRETCH | COMPLEX =>
      true
    _ => false
  }
}

///|
/// Parses the part after `=` in a declaration.
fn Parser::initializer(
  p : Parser,
  nested : Bool,
) -> Spanned[Initializer] raise ParseError {
  let a = p.i
  if !p.eat(LBRACE) {
    // Measurements can initialize a declaration. Array elements use expressions.
    let v = if nested {
      let e = p.expr(1)
      p.mark(a, Value::Expression(e))
    } else {
      p.value()
    }
    return p.mark(a, Initializer::Value(v))
  }
  p.enter()
  let items = [p.initializer(true)]
  while p.eat(COMMA) && p.peek() != RBRACE {
    items.push(p.initializer(true))
  }
  p.need(RBRACE)
  p.depth -= 1
  p.mark(a, Initializer::ArrayLiteral(items))
}

///|
/// Parses qubit, classical, constant, and input or output declarations.
///
/// ```qasm
/// qubit[2] q;
/// bit[2] c;
/// const float theta = pi / 2;
/// input angle[32] phase;
/// ```
///
/// A type followed by parentheses starts a cast such as `int[32](x)`.
fn Parser::declaration(p : Parser) -> Stmt raise ParseError {
  let k = p.peek()
  match k {
    QREG | CREG => {
      let v = p.legacy()
      LegacyDecl(v.ty, v.name)
    }
    QUBIT => {
      let ty = p.qubit_type()
      QuantumDecl(ty, p.name())
    }
    INPUT | OUTPUT => {
      p.i += 1
      let ty = p.value_type()
      let name = p.name()
      if k == INPUT {
        Input(ty, name)
      } else {
        Output(ty, name)
      }
    }
    CONST => {
      p.i += 1
      let ty = p.scalar_type()
      let name = p.name()
      p.need(EQUALS)
      Constant(ty, name, p.initializer(false))
    }
    _ => {
      let ty = p.value_type()
      if p.peek() == LPAREN {
        let cast = p.cast(ty)
        return Expression(p.tail(p.mark(ty.span.first, cast), 1))
      }
      let name = p.name()
      let init = if p.eat(EQUALS) { Some(p.initializer(false)) } else { None }
      ClassicalDecl(ty, name, init)
    }
  }
}

///|
/// Parses a brace-delimited scope.
///
/// ```qasm
/// {
///   h q[0];
///   c[0] = measure q[0];
/// }
/// ```
fn Parser::scope(p : Parser) -> Spanned[Array[Spanned[Stmt]]] raise ParseError {
  let a = p.i
  p.need(LBRACE)
  let xs = []
  while p.peek() != RBRACE {
    if p.peek() == Eof {
      raise p.err("expected '}' to close scope")
    }
    xs.push(p.statement())
  }
  p.i += 1
  p.mark(a, xs)
}

///|
/// Parses an expression up to the next infix operator weaker than `min_bp`.
/// `min_bp` means the minimum binding power for a Pratt parser.
///
/// An outer call uses `1` to accept every operator. When parsing the right
/// operand of `+` in `a + b * c`, the higher cutoff keeps `b * c` together.
fn Parser::expr(p : Parser, min_bp : Int32) -> Spanned[Expr] raise ParseError {
  p.enter()
  let a = p.i
  let k = p.peek()
  let v : Expr = match k {
    TILDE | EXCLAMATION_POINT | MINUS => {
      p.i += 1
      let kind : UnaryOp = match k {
        TILDE => BitNot
        MINUS => Neg
        _ => LogicalNot
      }
      let op = p.mark(a, kind)
      // Power binds tighter than unary minus, so -x ** 2 means -(x ** 2).
      Unary(op, p.expr(11))
    }
    LPAREN => {
      p.i += 1
      let e = p.expr(1)
      p.need(RPAREN)
      Group(e)
    }
    Identifier | POW => {
      let name = p.take()
      if k == POW || p.peek() == LPAREN {
        Call(name, p.arguments())
      } else {
        Identifier(name.value)
      }
    }
    DURATIONOF => {
      p.i += 1
      p.need(LPAREN)
      let body = p.scope()
      p.need(RPAREN)
      DurationOf(body)
    }
    BinaryIntegerLiteral
    | OctalIntegerLiteral
    | DecimalIntegerLiteral
    | HexIntegerLiteral => Literal(Integer(p.take().value))
    FloatLiteral => Literal(Float(p.take().value))
    ImaginaryLiteral => Literal(Imaginary(p.take().value))
    BooleanLiteral => Literal(Boolean(p.take().value is "true"))
    BitstringLiteral => Literal(Bits(p.take().value))
    TimingLiteral => Literal(Timing(p.take().value))
    HardwareQubit => HardwareQubit(p.take().value)
    _ =>
      if scalar(k) || k == ARRAY {
        let ty = p.value_type()
        p.cast(ty)
      } else {
        raise p.err("expected expression")
      }
  }
  let result = p.tail(p.mark(a, v), min_bp)
  p.depth -= 1
  result
}

///|
fn Parser::scalar_type(p : Parser) -> Spanned[Type] raise ParseError {
  p.enter()
  let a = p.i
  let k = p.peek()
  if !scalar(k) {
    raise p.err("expected scalar type")
  }
  p.i += 1
  let ty : Type = match k {
    BIT => Bit(p.width())
    INT => Int(p.width())
    UINT => UInt(p.width())
    ANGLE => Angle(p.width())
    FLOAT => Float(p.width())
    BOOL => Bool
    DURATION => Duration
    STRETCH => Stretch
    _ =>
      if p.eat(LBRACKET) {
        let inner = p.scalar_type()
        p.need(RBRACKET)
        Complex(Some(inner))
      } else {
        Complex(None)
      }
  }
  p.depth -= 1
  p.mark(a, ty)
}

///|
fn Parser::value_type(p : Parser) -> Spanned[Type] raise ParseError {
  if p.peek() == ARRAY {
    p.array_type(None)
  } else {
    p.scalar_type()
  }
}

///|
/// An array reference can specify a rank with `#dim` or list its dimensions.
fn Parser::array_type(
  p : Parser,
  access : Access?,
) -> Spanned[Type] raise ParseError {
  let a = p.i
  if access is Some(_) {
    p.i += 1
  }
  p.need(ARRAY)
  p.need(LBRACKET)
  let elem = p.scalar_type()
  p.need(COMMA)
  let ty : Type = match access {
    None => ArrayType(elem, p.expressions(RBRACKET))
    Some(mode) => {
      let dims : Dimensions = if p.eat(DIM) {
        p.need(EQUALS)
        Rank(p.expr(1))
      } else {
        Sizes(p.expressions(RBRACKET))
      }
      ArrayReference(mode, elem, dims)
    }
  }
  p.need(RBRACKET)
  p.mark(a, ty)
}

///|
fn Parser::formal_type(
  p : Parser,
  external : Bool,
) -> Spanned[Type] raise ParseError {
  match p.peek() {
    MUTABLE => p.array_type(Some(Mutable))
    READONLY => p.array_type(Some(ReadOnly))
    QUBIT if !external => p.qubit_type()
    CREG if external => {
      let a = p.i
      p.i += 1
      let ty = Type::CReg(p.width())
      p.mark(a, ty)
    }
    _ => p.scalar_type()
  }
}

///|
fn Parser::qubit_type(p : Parser) -> Spanned[Type] raise ParseError {
  let a = p.i
  p.i += 1
  let ty = Type::Qubit(p.width())
  p.mark(a, ty)
}

///|
fn Parser::set_items(p : Parser) -> Array[Spanned[Expr]] raise ParseError {
  p.need(LBRACE)
  let xs = p.expressions(RBRACE)
  p.need(RBRACE)
  xs
}

///|
/// Parses the operand names in a gate or calibration definition.
///
/// For `gate pair a, b { ... }`, it reads `a` and `b`. A `defcal` can also use `$0`.
fn Parser::names(
  p : Parser,
  hardware : Bool,
) -> Array[Spanned[StringView]] raise ParseError {
  let xs = []
  while true {
    xs.push(
      if hardware && p.peek() == HardwareQubit {
        p.take()
      } else {
        p.name()
      },
    )
    if !p.eat(COMMA) || (p.peek() != Identifier && p.peek() != HardwareQubit) {
      break
    }
  }
  xs
}

///|
/// Parses a comma-separated expression list. 
/// The caller consumes `stop`, and a trailing comma is allowed immediately before it.
fn Parser::expressions(
  p : Parser,
  stop : TokenKind,
) -> Array[Spanned[Expr]] raise ParseError {
  let xs = [p.expr(1)]
  while p.eat(COMMA) && p.peek() != stop {
    xs.push(p.expr(1))
  }
  xs
}

///|
/// Finishes a range after reading its optional start.
///
/// In `0:8`, the second expression is the stop. 
/// In `0:2:8`, it is the step.
fn Parser::range_after(
  p : Parser,
  a : Int32,
  start : Spanned[Expr]?,
) -> Spanned[Slice] raise ParseError {
  p.need(COLON)
  let middle = match p.peek() {
    COLON | COMMA | RBRACKET => None
    _ => Some(p.expr(1))
  }
  let (step, stop) = if p.eat(COLON) {
    (middle, Some(p.expr(1)))
  } else {
    (None, middle)
  }
  p.mark(a, Slice::{ start, step, stop, })
}

///|
fn Parser::arguments(
  p : Parser,
) -> Spanned[Array[Spanned[Expr]]] raise ParseError {
  let a = p.i
  p.need(LPAREN)
  let xs = if p.peek() == RPAREN { [] } else { p.expressions(RPAREN) }
  p.need(RPAREN)
  p.mark(a, xs)
}

///|
fn Parser::cast(p : Parser, ty : Spanned[Type]) -> Expr raise ParseError {
  p.need(LPAREN)
  let e = p.expr(1)
  p.need(RPAREN)
  Cast(ty, e)
}

///|
/// Extends an expression with indexing and infix operators.
fn Parser::tail(
  p : Parser,
  left : Spanned[Expr],
  min_bp : Int32,
) -> Spanned[Expr] raise ParseError {
  let mut lhs = left
  while true {
    if p.peek() == LBRACKET {
      let idx = p.indices()
      lhs = p.mark(left.span.first, Expr::Index(lhs, idx))
      continue
    }
    let k = p.peek()
    let bp = precedence(k)
    if bp < min_bp {
      break
    }
    let op = p.binary_op()
    // Let another power of the same precedence attach to the right operand.
    let rhs = p.expr(if k == DOUBLE_ASTERISK { bp } else { bp + 1 })
    lhs = p.mark(left.span.first, Expr::Binary(op, lhs, rhs))
  }
  lhs
}

///|
fn Parser::indices(p : Parser) -> Spanned[IndexList] raise ParseError {
  let a = p.i
  p.need(LBRACKET)
  let v : IndexList = if p.peek() == LBRACE {
    Set(p.set_items())
  } else {
    let xs = [p.index_item()]
    while p.eat(COMMA) && p.peek() != RBRACKET {
      xs.push(p.index_item())
    }
    Items(xs)
  }
  p.need(RBRACKET)
  p.mark(a, v)
}

///|
fn Parser::index_item(p : Parser) -> IndexItem raise ParseError {
  let a = p.i
  if p.peek() == COLON {
    return Range(p.range_after(a, None))
  }
  let e = p.expr(1)
  if p.peek() == COLON {
    Range(p.range_after(a, Some(e)))
  } else {
    Single(e)
  }
}

///|
fn Parser::binary_op(p : Parser) -> Spanned[BinaryOp] raise ParseError {
  let t = p.take()
  let value : BinaryOp = match t.value {
    "+" => Add
    "-" => Sub
    "*" => Mul
    "/" => Div
    "%" => Mod
    "**" => Pow
    "==" => Equal
    "!=" => NotEqual
    "<" => Less
    ">" => Greater
    "<=" => LessEqual
    ">=" => GreaterEqual
    "&" => BitAnd
    "|" => BitOr
    "^" => BitXor
    "&&" => LogicalAnd
    "||" => LogicalOr
    "<<" => ShiftLeft
    ">>" => ShiftRight
    _ => raise p.err("expected binary operator")
  }
  { span: t.span, value, }
}

///|
/// Parses the raw body of a calibration block.
///
/// For `cal { play(frame, wave); }`, it returns the text between the braces.
fn Parser::cal_body(p : Parser) -> Spanned[StringView] raise ParseError {
  p.need(LBRACE)
  let body = if p.peek() == CalibrationBlock {
    p.take()
  } else {
    p.mark(p.i, p.source[p.ts[p.i].start:p.ts[p.i].start])
  }
  p.need(RBRACE)
  body
}

///|
/// Parses the formal parameters of a definition.
///
/// For `gate my_gate(theta, phi) a, b { ... }`, the parameters are `theta` and `phi`.
fn[T] Parser::formals(
  p : Parser,
  read : (Parser) -> T raise ParseError,
) -> Array[T] raise ParseError {
  p.need(LPAREN)
  let xs = []
  if p.peek() != RPAREN {
    xs.push(read(p))
    while p.eat(COMMA) && p.peek() != RPAREN {
      xs.push(read(p))
    }
  }
  p.need(RPAREN)
  xs
}

///|
fn Parser::return_type(p : Parser) -> Spanned[Type]? raise ParseError {
  if p.eat(ARROW) {
    Some(p.scalar_type())
  } else {
    None
  }
}

///|
/// Parses gate, subroutine, extern, and calibration definitions.
///
/// ```qasm
/// gate pair(theta) a, b {
///   rx(theta) a;
///   cx a, b;
/// }
/// def read(qubit q) -> bit { return measure q; }
/// extern sample(float) -> float;
/// defcal x $0 {}
/// ```
fn Parser::definition(p : Parser) -> Stmt raise ParseError {
  let k = p.peek()
  p.i += 1
  let name = if k == DEFCAL &&
    (p.peek() == MEASURE || p.peek() == DELAY || p.peek() == RESET) {
    p.take()
  } else {
    p.name()
  }
  match k {
    EXTERN => {
      let args = p.formals(q => q.formal_type(true))
      let result = p.return_type()
      p.need(SEMICOLON)
      Extern(name, args, result)
    }
    DEFCAL => {
      let parameters = if p.peek() == LPAREN {
        p.formals(Parser::cal_parameter)
      } else {
        []
      }
      let operands = p.names(true)
      let result = p.return_type()
      let body = p.cal_body()
      Defcal({ target: name, parameters, operands, result, body, })
    }
    GATE => {
      let parameters = if p.peek() == LPAREN {
        p.formals(Parser::name)
      } else {
        []
      }
      let qubits = p.names(false)
      let body = p.scope()
      GateDef({ name, parameters, qubits, body, })
    }
    _ => {
      let parameters = p.formals(Parser::parameter)
      let result = p.return_type()
      let body = p.scope()
      Def({ name, parameters, result, body, })
    }
  }
}

///|
/// Reads old-style register syntax such as `qreg q[3];` and `creg c[2];`. 
/// The name comes before the optional size. 
/// In the newer syntax, `qubit[3] q;`, the size comes first.
fn Parser::legacy(p : Parser) -> Parameter raise ParseError {
  let a = p.i
  let k = p.peek()
  p.i += 1
  let name = p.name()
  let size = p.width()
  let ty : Type = if k == CREG { CReg(size) } else { QReg(size) }
  { name, ty: p.mark(a, ty), }
}

///|
/// Parses a typed formal parameter such as `qubit q` or `float[64] x`.
fn Parser::parameter(p : Parser) -> Spanned[Parameter] raise ParseError {
  let a = p.i
  let formal : Parameter = if p.peek() == CREG || p.peek() == QREG {
    p.legacy()
  } else {
    let ty = p.formal_type(false)
    let name = p.name()
    { ty, name, }
  }
  p.mark(a, formal)
}

///|
/// Parses one argument in a defcal header.
fn Parser::cal_parameter(p : Parser) -> Spanned[CalParameter] raise ParseError {
  let a = p.i
  let k = p.peek()
  let v : CalParameter = if scalar(k) {
    let ty = p.scalar_type()
    // After a type, parentheses start a cast and a name starts a formal parameter.
    if p.peek() == LPAREN {
      let c = p.cast(ty)
      Fixed(p.tail(p.mark(a, c), 1))
    } else {
      Formal({ ty, name: p.name(), })
    }
  } else if k == QREG ||
    k == CREG ||
    k == QUBIT ||
    k == READONLY ||
    k == MUTABLE {
    Formal(p.parameter().value)
  } else {
    Fixed(p.expr(1))
  }
  p.mark(a, v)
}

///|
#inline
fn precedence(k : TokenKind) -> Int32 {
  match k {
    DOUBLE_PIPE => 1
    DOUBLE_AMPERSAND => 2
    PIPE => 3
    CARET => 4
    AMPERSAND => 5
    EqualityOperator => 6
    ComparisonOperator => 7
    BitshiftOperator => 8
    PLUS | MINUS => 9
    ASTERISK | SLASH | PERCENT => 10
    DOUBLE_ASTERISK => 12
    _ => 0
  }
}

///|
#inline
fn modifier(k : TokenKind) -> Bool {
  k == INV || k == CTRL || k == NEGCTRL || k == POW
}
