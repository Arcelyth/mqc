///|
pub(all) struct NumberValue {
  value : @circuit.ParamExpr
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
  { value: @circuit.ParamExpr::constant(n.to_double()), integer: true, }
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
  { value: @circuit.ParamExpr::constant(n), integer: false, }
}

///|
/// Return the significant decimal digits and their power of ten.
fn decimal_parts(
  text : StringView,
  span : SourceRange,
) -> (StringView, Int64) raise BuildError {
  let (mantissa, exponent) = match text.find_by(c => c == 'e' || c == 'E') {
    Some(i) => {
      let exponent = @string.parse_int(text[i + 1:], radix=10) catch {
        _ => raise Invalid(span, "decimal exponent is out of range")
      }
      (text[:i], exponent.to_int64())
    }
    None => (text, 0L)
  }
  let fractional = match mantissa.find(".") {
    Some(i) => mantissa.length() - i - 1
    None => 0
  }
  let digits = mantissa.replace_all(old=".", new="").trim_start(chars="0")
  if digits.is_empty() {
    return ("0", 0L)
  }
  let significant = digits.trim_end(chars="0")
  let shift = digits.length() - significant.length() - fractional
  (significant, shift.to_int64() + exponent)
}

///|
/// Keep tick counts exact even when they exceed the precision of a Double.
fn ticks(text : StringView, span : SourceRange) -> UInt64 raise BuildError {
  let (digits, shift) = decimal_parts(text, span)
  guard shift >= 0L else {
    raise Invalid(span, "expected a whole number of hardware ticks")
  }
  guard digits.length().to_int64() + shift <= 20L else {
    raise Invalid(span, "hardware tick count exceeds UInt64 range")
  }
  let integer = if shift == 0L {
    digits
  } else {
    (digits.to_owned() + "0".repeat(shift.to_int()))[:]
  }
  @string.parse_uint64(integer, radix=10) catch {
    _ => raise Invalid(span, "hardware tick count exceeds UInt64 range")
  }
}

///|
/// Scale large tick counts without rounding them to Double.
fn decimal_ratio(
  value : Double,
  span : SourceRange,
) -> (@bigint.BigInt, @bigint.BigInt) raise BuildError {
  if value.abs() <= 9007199254740991.0 && value == value.floor() {
    return (@bigint.BigInt::from_int64(value.to_int64()), 1N)
  }
  let (digits, shift) = decimal_parts(value.abs().to_string(), span)
  let n = @string.parse_bigint(digits, radix=10) catch {
    _ => raise Invalid(span, "invalid duration scale factor")
  }
  let signed = if value < 0.0 { -n } else { n }
  let scale = 10N.pow(@bigint.BigInt::from_int64(shift.abs()))
  if shift < 0L {
    (signed, scale)
  } else {
    (signed * scale, 1N)
  }
}

///|
pub fn duration_literal(
  text : StringView,
  span : SourceRange,
) -> TimeValue raise BuildError {
  fn physical(digits : StringView) -> Double raise BuildError {
    let value = @string.parse_double(
      digits.trim_end().replace_all(old="_", new=""),
    ) catch {
      _ => raise Invalid(span, "invalid duration literal")
    }
    guard value.is_finite() && value >= 0.0 else {
      raise Invalid(span, "duration must be finite and nonnegative")
    }
    value
  }
  match text {
    [.. digits, 'd', 't'] =>
      Ticks(
        @bigint.BigInt::from_uint64(
          ticks(digits.trim_end().replace_all(old="_", new=""), span),
        ),
      )
    [.. digits, 'n', 's'] => Physical(physical(digits), Ns)
    [.. digits, 'u' | 'µ', 's'] => Physical(physical(digits), Us)
    [.. digits, 'm', 's'] => Physical(physical(digits), Ms)
    [.. digits, 's'] => Physical(physical(digits), S)
    _ => raise Invalid(span, "expected a duration unit")
  }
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
  Time(TimeValue, SourceRange)
  Parameter(Int32, SourceRange)
  Function(SourceRange, (Double) -> Double, NumericExpr)
  Negative(SourceRange, NumericExpr)
  Arithmetic(SourceRange, ArithmeticOp, NumericExpr, NumericExpr)
}

///|
pub fn NumericExpr::negative(
  self : NumericExpr,
  span : SourceRange,
) -> NumericExpr {
  match self {
    Time(t, _) => Time(-t, span)
    _ => Negative(span, self)
  }
}

///|
pub fn NumericExpr::binary(
  left : NumericExpr,
  op : ArithmeticOp,
  right : NumericExpr,
  span : SourceRange,
) -> NumericExpr raise BuildError {
  match (left, right) {
    (Time(a, _), Time(b, _)) => a.combine(op, b, span)
    (Time(t, _), scalar) if op is (Mul | Div) =>
      Time(t.scale(scalar.factor(span), op is Div, span), span)
    (scalar, Time(t, _)) if op is Mul =>
      Time(t.scale(scalar.factor(span), false, span), span)
    (Time(_, _), _) | (_, Time(_, _)) =>
      raise Invalid(span, "invalid duration arithmetic")
    _ => Arithmetic(span, op, left, right)
  }
}

///|
fn NumericExpr::factor(
  self : NumericExpr,
  span : SourceRange,
) -> Double raise BuildError {
  guard self.eval([]).value is Constant(n) else {
    raise Invalid(span, "duration requires a constant scale factor")
  }
  n
}

///|
pub fn NumericExpr::eval(
  self : NumericExpr,
  params : Array[@circuit.ParamExpr],
) -> NumberValue raise BuildError {
  let (span, result) = match self {
    Fixed(n) => return n
    Time(_, span) => raise Invalid(span, "expected a number, found a duration")
    Parameter(i, span) => {
      guard params.get(i) is Some(value) else {
        raise Invalid(span, "expected a compile-time integer")
      }
      return { value, integer: false, }
    }
    Function(span, f, arg) => {
      guard arg.eval(params).value is Constant(x) else {
        raise Invalid(span, "math functions require a constant argument")
      }
      (span, { value: @circuit.ParamExpr::constant(f(x)), integer: false, })
    }
    Negative(span, e) => {
      let n = e.eval(params)
      guard n.value is Constant(x) else { return { ..n, value: -n.value, } }
      (span, { ..n, value: @circuit.ParamExpr::constant(-x), })
    }
    Arithmetic(span, op, l, r) =>
      (span, op.apply(span, l.eval(params), r.eval(params)))
  }
  guard result.value is Constant(value) else { return result }
  guard value.is_finite() else {
    raise Invalid(span, "numeric expression must be finite")
  }
  if result.integer && (value < -2147483648.0 || value > 2147483647.0) {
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
  guard a.value is Constant(x) && c.value is Constant(y) else {
    let value = match op {
      Add => a.value + c.value
      Sub => a.value - c.value
      Mul => a.value * c.value
      Div => {
        guard c.value.constant_value() != Some(0.0) else {
          raise Invalid(span, "division by zero")
        }
        a.value / c.value
      }
      Mod | Pow => raise Invalid(span, "unsupported symbolic operator")
    }
    return { value, integer: false, }
  }
  let value = match op {
    Add => x + y
    Sub => x - y
    Mul => x * y
    Div => if integer { @math.trunc(x / y) } else { x / y }
    Mod if integer && y != 0 => x - @math.trunc(x / y) * y
    Pow if !integer || y >= 0 => @math.pow(x, y)
    _ => raise Invalid(span, "unsupported arithmetic operation")
  }
  { value: @circuit.ParamExpr::constant(value), integer, }
}
