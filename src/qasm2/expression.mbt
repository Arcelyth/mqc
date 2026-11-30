///|
priv enum Expr {
  Constant(Double)
  Parameter(Int32)
  Unary(TokenKind, Expr)
  Binary(TokenKind, Expr, Expr)
}

///|
fn Expr::evaluate(
  self : Expr,
  params : Array[Double],
  span : Span,
  depth : Int32,
) -> Double raise Qasm2Error {
  // TODO
  panic()
}
