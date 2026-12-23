///|
#inline
fn arithmetic_op(
  op : Spanned[BinaryOp],
) -> @builder.ArithmeticOp raise @builder.BuildError {
  match op.value {
    Add => Add
    Sub => Sub
    Mul => Mul
    Div => Div
    Mod => Mod
    Pow => Pow
    _ => raise op.span.build_error("unsupported arithmetic operator")
  }
}

///|
fn eval_integer(
  symbols : SymbolTable,
  expr : Spanned[Expr],
  constant~ : Bool = false,
) -> Int32 raise @builder.BuildError {
  eval_expr(symbols, expr, constant~).integer(expr.span)
}

///|
fn eval_initializer(
  symbols : SymbolTable,
  init : Spanned[Initializer],
  constant~ : Bool = false,
) -> EvalValue raise @builder.BuildError {
  guard init.value is Value({ value: Expression(expr), .. }) else {
    raise init.span.build_error("expected a constant initializer")
  }
  let value = eval_expr(symbols, expr, constant~)
  guard !(value is Symbolic(_, _)) else {
    raise expr.span.build_error("expected a constant value")
  }
  value
}

///|
fn eval_name(
  symbols : SymbolTable,
  name : StringView,
  span : Span,
  constant : Bool,
) -> EvalValue raise @builder.BuildError {
  if @builder.math_constant(name) is Some(n) {
    return Real(n, None)
  }
  match symbols.resolve(name.to_owned()) {
    Some(Const(value)) | Some(Input(value)) => value
    Some(Formal(Angle(i))) =>
      Symbolic(Parameter(i, span.source_range()), Float(None))
    Some(Formal(Qubit(_))) =>
      raise span.build_error("qubit used as a numeric parameter")
    Some(Decl(Duration(t))) if !constant => Duration(t)
    Some(Index(_, _)) if constant =>
      raise span.build_error("loop variable '\{name}' is not a constant")
    Some(Index(index, ty)) => Integer(index(), ty)
    _ => raise span.build_error("unknown numeric parameter '\{name}'")
  }
}

///|
fn integer_literal(
  text : StringView,
  span : Span,
  negative~ : Bool = false,
) -> EvalValue raise @builder.BuildError {
  let digits = text.replace_all(old="_", new="")
  let (value, radix) = match digits[:] {
    ['0', 'b' | 'B', .. rest] => (rest, 2)
    ['0', 'x' | 'X', .. rest] => (rest, 16)
    ['0', 'o', .. rest] => (rest, 8)
    _ => (digits[:], 10)
  }
  // Parse the sign with the digits so the smallest Int32 fits.
  let signed = if negative { ("-" + value.to_owned())[:] } else { value }
  let n = @string.parse_int(signed, radix~) catch {
    _ => raise span.build_error("integer outside supported range")
  }
  Integer(n, Int(None))
}

///|
fn float_literal(
  text : StringView,
  span : Span,
) -> EvalValue raise @builder.BuildError {
  let n = @string.parse_double(text.replace_all(old="_", new="")) catch {
    _ => raise span.build_error("invalid float literal")
  }
  guard n.is_finite() else {
    raise span.build_error("float literal must be finite")
  }
  Real(n, None)
}

///|
fn eval_literal(
  literal : Literal,
  span : Span,
) -> EvalValue raise @builder.BuildError {
  match literal {
    Boolean(b) => Boolean(b)
    Timing(text) =>
      Duration(@builder.duration_literal(text, span.source_range()))
    Integer(text) => integer_literal(text, span)
    Float(text) => float_literal(text, span)
    Bits(text) => {
      let digits = text[1:text.length() - 1].replace_all(old="_", new="")
      let bits = @string.parse_bigint(digits, radix=2) catch {
        _ => raise span.build_error("invalid bit string")
      }
      Bits(bits, Some(digits.length()))
    }
    Imaginary(_) => raise span.build_error("complex values are unsupported")
  }
}

///|
fn eval_expr(
  symbols : SymbolTable,
  expr : Spanned[Expr],
  constant~ : Bool = false,
  depth~ : Int32 = 0,
) -> EvalValue raise @builder.BuildError {
  guard depth < 256 else {
    raise expr.span.build_error("expression is too deeply nested")
  }
  fn eval(e : Spanned[Expr]) -> EvalValue raise @builder.BuildError {
    eval_expr(symbols, e, constant~, depth=depth + 1)
  }
  match expr.value {
    Literal(literal) => eval_literal(literal, expr.span)
    Identifier(name) => eval_name(symbols, name, expr.span, constant)
    Group(inner) => eval(inner)
    Cast(ty, arg) =>
      eval(arg).convert(resolve_type(ty, symbols), expr.span, explicit=true)
    Unary({ value: Neg, .. }, { value: Literal(Integer(text)), .. }) =>
      integer_literal(text, expr.span, negative=true)
    Unary(op, arg) => eval(arg).unary(op)
    Binary(op, left, right) => {
      let a = eval(left)
      match op.value {
        LogicalAnd | LogicalOr => {
          let value = a.truth(left.span)
          if value != (op.value is LogicalAnd) {
            ignore(binary_type(op, a.ty(), expr_type(symbols, right)))
            return Boolean(value)
          }
          let b = eval(right)
          ignore(binary_type(op, a.ty(), b.ty()))
          Boolean(b.truth(right.span))
        }
        _ => a.binary(op, eval(right))
      }
    }
    Call(name, args) => eval_call(name.value, args.value.map(eval), expr.span)
    Index(base, { value: Items([Single(i)]), .. }) => {
      let value = eval(base)
      let position = eval(i)
      ignore(index_type(value.ty(), position.ty(), i.span))
      let (bits, w) = value.bit_pattern(base.span)
      let index = position.integer(i.span)
      guard index >= -w && index < w else {
        raise i.span.build_error("bit index out of bounds")
      }
      Bits((bits >> (if index < 0 { index + w } else { index })) & 1N, None)
    }
    _ => raise expr.span.build_error("unsupported constant expression")
  }
}

///|
fn eval_call(
  name : StringView,
  args : Array[EvalValue],
  span : Span,
) -> EvalValue raise @builder.BuildError {
  let result = call_type(name, args.map(a => a.ty()), span)
  match (name, args) {
    ("rotl" | "rotr", [arg, distance]) => {
      let (bits, width) = arg.bit_pattern(span)
      let n = distance.integer(span) % width
      let shift = if name == "rotl" { n } else { -n }
      let left = if shift < 0 { shift + width } else { shift }
      let result = ((bits << left) & ((1N << width) - 1N)) |
        (bits >> (width - left))
      arg.with_bits(result, width, span)
    }
    ("pow", [a, Integer(b, _)]) if b < 0 =>
      a.binary({ value: Pow, span, }, Real(b.to_double(), None))
    ("pow", [a, b]) => a.binary({ value: Pow, span, }, b)
    ("mod", [a, b]) => {
      if a is Integer(_, _) && b is Integer(_, _) {
        return a.binary({ value: Mod, span, }, b)
      }
      let x = a.real(span)
      let y = b.real(span)
      guard y != 0.0 else { raise span.build_error("division by zero") }
      let n = x - @math.trunc(x / y) * y
      guard n.is_finite() else {
        raise span.build_error("numeric expression must be finite")
      }
      Real(n, None)
    }
    ("popcount", [Bits(bits, _)]) => {
      let mut count = 0
      for byte in bits.to_octets() {
        count += byte.popcnt()
      }
      Integer(count, UInt(None))
    }
    (_, [arg]) => {
      guard @builder.math_function(name) is Some(f) else {
        raise span.build_error("unknown math function '\{name}'")
      }
      let expr = @builder.NumericExpr::Function(
        span.source_range(),
        f,
        arg.numeric(span),
      )
      if arg is Symbolic(_, _) {
        Symbolic(expr, result)
      } else {
        EvalValue::fold(expr, result, span)
      }
    }
    _ => raise span.build_error("invalid arguments for '\{name}'")
  }
}
