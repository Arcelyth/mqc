///|
pub(all) struct NumberValue {
  value : Double
  integer : Bool
}

///|
pub fn math_constant(name : StringView) -> Double? {
  match name {
    "pi" | "π" => Some(@math.PI)
    "tau" | "τ" => Some(2 * @math.PI)
    "euler" | "ℇ" => Some(@math.exp(1))
    _ => None
  }
}

///|
pub fn math_function(name : StringView) -> ((Double) -> Double)? {
  match name {
    "arccos" => Some(@math.acos)
    "arcsin" => Some(@math.asin)
    "arctan" => Some(@math.atan)
    "ceiling" => Some(@math.ceil)
    "cos" => Some(@math.cos)
    "exp" => Some(@math.exp)
    "floor" => Some(@math.floor)
    "log" => Some(@math.ln)
    "sin" => Some(@math.sin)
    "sqrt" => Some(x => x.sqrt())
    "tan" => Some(@math.tan)
    _ => None
  }
}

///|
fn parse_integer(text : StringView) -> Int32 raise {
  let digits = text.replace_all(old="_", new="")
  if digits.has_prefix("0b") || digits.has_prefix("0B") {
    @string.parse_int(digits[2:], radix=2)
  } else if digits.has_prefix("0x") || digits.has_prefix("0X") {
    @string.parse_int(digits[2:], radix=16)
  } else if digits.has_prefix("0o") {
    @string.parse_int(digits[2:], radix=8)
  } else {
    @string.parse_int(digits, radix=10)
  }
}

///|
pub fn integer_literal(
  text : StringView,
  span : SourceRange,
) -> NumberValue raise BuildError {
  let n = parse_integer(text) catch {
    _ => raise Invalid(span, "integer outside supported range")
  }
  { value: n.to_double(), integer: true, }
}

///|
pub fn float_literal(
  text : StringView,
  span : SourceRange,
) -> NumberValue raise BuildError {
  let n = @string.parse_double(text.replace_all(old="_", new="")) catch {
    _ => raise Invalid(span, "invalid float literal")
  }
  guard n.is_finite() else {
    raise Invalid(span, "float literal must be finite")
  }
  { value: n, integer: false, }
}

///|
pub(all) enum ArithmeticOp {
  Add
  Sub
  Mul
  Div
  Mod
  Pow
}

///|
pub(all) enum NumericExpr {
  Fixed(NumberValue)
  Parameter(Int32, SourceRange)
  Function(SourceRange, (Double) -> Double, NumericExpr)
  Negative(SourceRange, NumericExpr)
  Arithmetic(SourceRange, ArithmeticOp, NumericExpr, NumericExpr)
}

///|
pub fn NumericExpr::eval(
  self : NumericExpr,
  params : Array[Double],
) -> NumberValue raise BuildError {
  let (span, result) = match self {
    Fixed(n) => return n
    Parameter(i, span) => {
      guard params.get(i) is Some(value) else {
        raise Invalid(span, "expected a compile-time integer")
      }
      return { value, integer: false, }
    }
    Function(span, f, arg) =>
      (span, { value: f(arg.eval(params).value), integer: false, })
    Negative(span, e) => {
      let n = e.eval(params)
      (span, { ..n, value: -n.value, })
    }
    Arithmetic(span, op, l, r) =>
      (span, op.apply(span, l.eval(params), r.eval(params)))
  }
  guard result.value.is_finite() else {
    raise Invalid(span, "numeric expression must be finite")
  }
  if result.integer &&
    (result.value < -2147483648.0 || result.value > 2147483647.0) {
    raise Invalid(span, "integer outside supported range")
  }
  result
}

///|
fn ArithmeticOp::apply(
  op : ArithmeticOp,
  span : SourceRange,
  a : NumberValue,
  c : NumberValue,
) -> NumberValue raise BuildError {
  let integer = a.integer && c.integer
  let x = a.value
  let y = c.value
  let value = match op {
    Add => x + y
    Sub => x - y
    Mul => x * y
    Div => if integer { @math.trunc(x / y) } else { x / y }
    Mod if integer && y != 0 => x - @math.trunc(x / y) * y
    Pow if !integer || y >= 0 => @math.pow(x, y)
    _ => raise Invalid(span, "unsupported arithmetic operation")
  }
  { value, integer, }
}
