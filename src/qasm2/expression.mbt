///|
priv enum Expr {
  Constant(Double)
  Parameter(Int32)
  Unary(TokenKind, Expr)
  Binary(TokenKind, Expr, Expr)
}

///|
fn unary_expression(
  operator : TokenKind,
  operand : Expr,
  span : Span,
) -> Expr raise Qasm2Error {
  match operand {
    Constant(value) => Constant(apply_unary(operator, value, span))
    _ => Unary(operator, operand)
  }
}

///|
fn Expr::evaluate(
  self : Expr,
  params : Array[Double],
  span : Span,
  depth : Int32,
) -> Double raise Qasm2Error {
  guard depth < 256 else {
    raise span.error("parameter expression is too deeply nested")
  }
  match self {
    Constant(value) => value
    Parameter(index) => params[index]
    Unary(operator, operand) =>
      apply_unary(operator, operand.evaluate(params, span, depth + 1), span)
    Binary(operator, left, right) =>
      apply_binary(
        operator,
        left.evaluate(params, span, depth + 1),
        right.evaluate(params, span, depth + 1),
        span,
      )
  }
}

///|
fn apply_unary(
  operator : TokenKind,
  x : Double,
  span : Span,
) -> Double raise Qasm2Error {
  let value = match operator {
    Minus => -x
    Sin => @math.sin(x)
    Cos => @math.cos(x)
    Tan => @math.tan(x)
    Exp => @math.exp(x)
    Ln => @math.ln(x)
    Sqrt => x.sqrt()
    _ => abort("invalid unary expression operator")
  }
  finite(value, span)
}

///|
fn apply_binary(
  operator : TokenKind,
  left : Double,
  right : Double,
  span : Span,
) -> Double raise Qasm2Error {
  let value = match operator {
    Plus => left + right
    Minus => left - right
    Star => left * right
    Slash => left / right
    Caret => @math.pow(left, right)
    _ => abort("invalid binary expression operator")
  }
  finite(value, span)
}

///|
fn finite(value : Double, span : Span) -> Double raise Qasm2Error {
  guard value.is_finite() else {
    raise span.error("parameter expression is not finite")
  }
  value
}
