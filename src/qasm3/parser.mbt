///|
priv struct Parser {
  source : String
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
  { start, end, first: a, limit: p.i, }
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
  let ts = lex(source) catch {
    Invalid(at, msg) => raise diagnostic(source, at, at, msg)
  }
  let p : Parser = { source, ts, i: 0, depth: 0, }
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
fn Parser::definition(p : Parser) -> Stmt raise ParseError {
  // TODO
  panic()
}

///|
fn Parser::modified_gate(p : Parser) -> Stmt raise ParseError {
  // TODO
  panic()
}

///|
fn Parser::cal_body(p : Parser) -> Spanned[StringView] raise ParseError {
  // TODO
  panic()
}

///|
fn Parser::operand(p : Parser) -> Spanned[Operand] raise ParseError {
  // TODO
  panic()
}

///|
fn Parser::value(p : Parser) -> Spanned[Value] raise ParseError {
  // TODO
  panic()
}

///|
fn Parser::indexed(p : Parser) -> Spanned[LValue] raise ParseError {
  // TODO
  panic()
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
fn Parser::expr_statement(p : Parser) -> Stmt raise ParseError {
  // TODO
  panic()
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
fn Parser::declaration(p : Parser) -> Stmt raise ParseError {
  // TODO
  panic()
}

///|
fn Parser::scope(p : Parser) -> Spanned[Array[Spanned[Stmt]]] raise ParseError {
  // TODO
  panic()
}

///|
fn Parser::operands(p : Parser) -> Array[Spanned[Operand]] raise ParseError {
  // TODO
  panic()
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
    Identifier => {
      let name = p.take()
      if p.peek() == LPAREN {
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
fn Parser::set_items(p : Parser) -> Array[Spanned[Expr]] raise ParseError {
  p.need(LBRACE)
  let xs = p.expressions(RBRACE)
  p.need(RBRACE)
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
