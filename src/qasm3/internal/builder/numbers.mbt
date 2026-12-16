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
/// Keep tick counts exact even when they exceed the precision of a Double.
fn ticks(text : StringView, span : SourceRange) -> UInt64 raise BuildError {
  fn count(digits : StringView) -> UInt64 raise BuildError {
    @string.parse_uint64(digits, radix=10) catch {
      _ => raise Invalid(span, "hardware tick count exceeds UInt64 range")
    }
  }
  if !text.contains_char('.') &&
    !text.contains_char('e') &&
    !text.contains_char('E') {
    return count(text)
  }
  let (mantissa, exponent) = match text.find_by(c => c == 'e' || c == 'E') {
    Some(i) => {
      let exponent = @string.parse_int(text[i + 1:], radix=10) catch {
        _ => raise Invalid(span, "hardware tick exponent is out of range")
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
    return 0UL
  }
  let significant = digits.trim_end(chars="0")
  let shift = (digits.length() - significant.length() - fractional).to_int64() +
    exponent
  guard shift >= 0L else {
    raise Invalid(span, "expected a whole number of hardware ticks")
  }
  guard shift <= 19L else {
    raise Invalid(span, "hardware tick count exceeds UInt64 range")
  }
  count(significant.to_owned() + "0".repeat(shift.to_int()))
}

///|
pub fn duration_literal(
  text : StringView,
  span : SourceRange,
) -> @circuit.Duration raise BuildError {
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
      Dt(ticks(digits.trim_end().replace_all(old="_", new=""), span))
    [.. digits, 'n', 's'] => Ns(physical(digits))
    [.. digits, 'u' | 'µ', 's'] => Us(physical(digits))
    [.. digits, 'm', 's'] => Ms(physical(digits))
    [.. digits, 's'] => S(physical(digits))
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
  Parameter(Int32, SourceRange)
  Function(SourceRange, (Double) -> Double, NumericExpr)
  Negative(SourceRange, NumericExpr)
  Arithmetic(SourceRange, ArithmeticOp, NumericExpr, NumericExpr)
}

///|
pub fn NumericExpr::eval(
  self : NumericExpr,
  params : Array[@circuit.ParamExpr],
) -> NumberValue raise BuildError {
  let (span, result) = match self {
    Fixed(n) => return n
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
