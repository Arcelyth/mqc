///|
using @semantic {type EvalValue}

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
fn eval_constant(
  symbols : SymbolTable,
  init : Spanned[Initializer],
) -> EvalValue raise @builder.BuildError {
  guard init.value is Value({ value: Expression(expr), .. }) else {
    raise init.span.build_error("expected a constant initializer")
  }
  let value = eval_const_expr(symbols, expr)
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
    Some(Local(_, cell)) => {
      guard !constant else {
        raise span.build_error("variable '\{name}' is not a constant")
      }
      guard cell.val is Some(value) else {
        raise span.build_error("read of uninitialized variable '\{name}'")
      }
      value
    }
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
fn eval_const_integer(
  symbols : SymbolTable,
  expr : Spanned[Expr],
) -> Int32 raise @builder.BuildError {
  eval_const_expr(symbols, expr).integer(expr.span.source_range())
}

///|
fn eval_const_expr(
  symbols : SymbolTable,
  expr : Spanned[Expr],
  depth~ : Int32 = 0,
) -> EvalValue raise @builder.BuildError {
  guard depth < 256 else {
    raise expr.span.build_error("expression is too deeply nested")
  }
  fn eval(e : Spanned[Expr]) -> EvalValue raise @builder.BuildError {
    eval_const_expr(symbols, e, depth=depth + 1)
  }
  match expr.value {
    Identifier(name) => eval_name(symbols, name, expr.span, true)
    Group(inner) => eval(inner)
    Cast(ty, arg) =>
      eval(arg).convert(
        resolve_type(ty, symbols),
        expr.span.source_range(),
        explicit=true,
      )
    Unary({ value: Neg, .. }, { value: Literal(Integer(text)), .. }) =>
      integer_literal(text, expr.span, negative=true)
    Unary(op, arg) => eval_unary(eval(arg), op)
    Binary(op, left, right) => {
      let lhs = eval(left)
      if short_circuit(symbols, lhs, op, right) is Some(result) {
        return result
      }
      eval_binary(lhs, op, eval(right))
    }
    Call(name, args) => {
      if symbols.resolve(name.value.to_owned()) is Some(Routine(_, _, _, _)) {
        raise name.span.build_error("subroutine call is not allowed here")
      }
      @semantic.eval_builtin(
        name.value,
        args.value.map(eval),
        expr.span.source_range(),
      )
    }
    Index(base, { value: Items([Single(i)]), .. }) =>
      eval(base).index(eval(i), base.span.source_range(), i.span.source_range())
    Literal(literal) => eval_literal(literal, expr.span)
    _ => raise expr.span.build_error("unsupported constant expression")
  }
}

///|
/// Check if short-circuit eval is valid.
fn short_circuit(
  symbols : SymbolTable,
  lhs : EvalValue,
  op : Spanned[BinaryOp],
  right : Spanned[Expr],
) -> EvalValue? raise @builder.BuildError {
  guard op.value is (LogicalAnd | LogicalOr) else { return None }
  let value = lhs.truth(op.span.source_range())
  if value == (op.value is LogicalAnd) {
    return None
  }
  ignore(binary_type(op, lhs.ty(), expr_type(symbols, right)))
  Some(Boolean(value))
}

///|
fn eval_unary(
  value : EvalValue,
  op : Spanned[UnaryOp],
) -> EvalValue raise @builder.BuildError {
  let span = op.span.source_range()
  ignore(unary_type(op, value.ty()))
  match op.value {
    LogicalNot => Boolean(!value.truth(span))
    BitNot => {
      let (bits, w) = value.bit_pattern(span)
      value.with_bits(bits ^ ((1N << w) - 1N), w, span)
    }
    Neg => value.negative(span)
  }
}

///|
/// Keep the left operand's width. Bits shifted past either end are discarded.
fn eval_bitwise(
  lhs : EvalValue,
  op : BinaryOp,
  rhs : EvalValue,
  span : @builder.SourceRange,
) -> EvalValue raise @builder.BuildError {
  let (a, w) = lhs.bit_pattern(span)
  let value = match op {
    ShiftLeft | ShiftRight => {
      let count = rhs.integer(span)
      guard count >= 0 else { raise Invalid(span, "negative shift count") }
      if count >= w {
        0N
      } else if op is ShiftRight {
        a >> count
      } else {
        (a << count) & ((1N << w) - 1N)
      }
    }
    _ => {
      let (b, _) = rhs.bit_pattern(span)
      match op {
        BitAnd => a & b
        BitOr => a | b
        BitXor => a ^ b
        _ => raise Invalid(span, "expected a bitwise operator")
      }
    }
  }
  lhs.with_bits(value, w, span)
}

///|
fn eval_binary(
  lhs : EvalValue,
  op : Spanned[BinaryOp],
  rhs : EvalValue,
) -> EvalValue raise @builder.BuildError {
  let span = op.span.source_range()
  if op.value is (Add | Sub | Mul | Div | Mod | Pow) {
    return lhs.arithmetic(arithmetic_op(op), rhs, span)
  }
  ignore(binary_type(op, lhs.ty(), rhs.ty()))
  match op.value {
    LogicalAnd => Boolean(lhs.truth(span) && rhs.truth(span))
    LogicalOr => Boolean(lhs.truth(span) || rhs.truth(span))
    BitAnd | BitOr | BitXor | ShiftLeft | ShiftRight =>
      eval_bitwise(lhs, op.value, rhs, span)
    _ => {
      let order = lhs.compare_values(rhs, span)
      Boolean(
        match op.value {
          Equal => order == 0
          NotEqual => order != 0
          Less => order < 0
          LessEqual => order <= 0
          Greater => order > 0
          GreaterEqual => order >= 0
          _ => raise op.span.build_error("expected a comparison")
        },
      )
    }
  }
}
