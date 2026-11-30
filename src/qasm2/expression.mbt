///|
priv enum Expr {
  Constant(Double)
  Parameter(Int32)
  Unary(TokenKind, Expr)
  Binary(TokenKind, Expr, Expr)
}
