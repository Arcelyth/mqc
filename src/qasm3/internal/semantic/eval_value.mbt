///|
using @builder {type SourceRange, type BuildError}

///|
/// Keep bit widths for casts and bitwise operations. Gate arguments that
/// depend on an input or a gate parameter must wait for parameter binding.
pub(all) enum EvalValue {
  Integer(Int32, Type)
  Real(Double, Int32?)
  Boolean(Bool)
  Bits(@bigint.BigInt, Int32?)
  Duration(@builder.TimeValue)
  Symbolic(@builder.NumericExpr, Type)
}

///|
pub fn EvalValue::ty(self : EvalValue) -> Type {
  match self {
    Integer(_, ty) | Symbolic(_, ty) => ty
    Real(_, width) => Float(width)
    Boolean(_) => Bool
    Bits(_, width) => Bit(width)
    Duration(_) => Duration
  }
}

///|
pub fn EvalValue::integer(
  self : EvalValue,
  span : SourceRange,
) -> Int32 raise BuildError {
  guard self is Integer(n, _) else {
    raise Invalid(span, "expected a constant integer")
  }
  n
}

///|
fn EvalValue::real(
  self : EvalValue,
  span : SourceRange,
) -> Double raise BuildError {
  match self {
    Integer(n, _) => n.to_double()
    Real(n, _) => n
    _ => raise Invalid(span, "expected a constant number")
  }
}

///|
pub fn EvalValue::truth(
  self : EvalValue,
  span : SourceRange,
) -> Bool raise BuildError {
  match self {
    Boolean(b) => b
    Integer(i, _) => i != 0
    Bits(n, _) => n != 0N
    Real(x, _) => x != 0.0
    _ => raise Invalid(span, "expected a constant condition")
  }
}

///|
pub fn EvalValue::numeric(
  self : EvalValue,
  span : SourceRange,
) -> @builder.NumericExpr raise BuildError {
  match self {
    Duration(t) => Time(t, span)
    Symbolic(expr, _) => expr
    Integer(_, _) | Real(_, _) =>
      Fixed({
        value: @circuit.ParamExpr::constant(self.real(span)),
        integer: self is Integer(_, _),
      })
    _ => raise Invalid(span, "expected a numeric expression")
  }
}

///|
/// Reuse the arithmetic and duration checks used by gate expressions.
fn EvalValue::fold(
  expr : @builder.NumericExpr,
  ty : Type,
  span : SourceRange,
) -> EvalValue raise BuildError {
  if expr is Time(t, _) {
    return Duration(t)
  }
  let n = expr.eval([])
  guard n.value is Constant(value) else { return Symbolic(expr, ty) }
  if n.integer {
    EvalValue::Integer(value.to_int(), Int(None)).convert(ty, span)
  } else {
    EvalValue::Real(value, None).convert(ty, span)
  }
}

///|
pub fn EvalValue::coerce(
  self : EvalValue,
  target : Type,
  span : SourceRange,
) -> EvalValue raise BuildError {
  match (self, target) {
    (Boolean(_), Int(_) | UInt(_) | Float(_)) =>
      self.convert(target, span, explicit=true)
    (Symbolic(_, _), Float(_) | Angle(_)) | (Real(_, _), Angle(_)) =>
      Symbolic(self.numeric(span), target)
    _ => self.convert(target, span)
  }
}

///|
pub fn EvalValue::convert(
  self : EvalValue,
  target : Type,
  span : SourceRange,
  explicit~ : Bool = false,
) -> EvalValue raise BuildError {
  if explicit && !self.ty().can_cast_to(target) {
    raise Invalid(span, "invalid cast between these types")
  }
  match (self, target) {
    (Boolean(_), Bool) | (Duration(_), Duration) if !explicit => self
    (Bits(bits, n), Bit(w)) if w.unwrap_or(1) == n.unwrap_or(1) => Bits(bits, w)
    (_, Bool) if explicit => Boolean(self.truth(span))
    (Boolean(b), Bit(w)) if explicit && w.unwrap_or(1) == 1 =>
      Bits(if b { 1N } else { 0N }, w)
    (Integer(_, _), Bit(w)) if explicit => {
      let (bits, _) = self.bit_pattern(span)
      Bits(bits, w)
    }
    (_, Int(_) | UInt(_)) => {
      let n = self.to_integer(target, span, explicit)
      guard target.fits_integer(n) else {
        raise Invalid(span, "constant does not fit its integer type")
      }
      Integer(n, target)
    }
    (_, Float(w)) => {
      let n = match self {
        Boolean(b) if explicit => if b { 1.0 } else { 0.0 }
        _ => self.real(span)
      }
      match w {
        None | Some(64) => Real(n, w)
        Some(32) => {
          let rounded = Float::from_double(n).to_double()
          guard rounded.is_finite() else {
            raise Invalid(span, "constant exceeds float[32] range")
          }
          Real(rounded, w)
        }
        _ => raise Invalid(span, "unsupported floating-point precision")
      }
    }
    _ => raise Invalid(span, "incompatible constant type")
  }
}

///|
fn EvalValue::to_integer(
  self : EvalValue,
  target : Type,
  span : SourceRange,
  explicit : Bool,
) -> Int32 raise BuildError {
  match self {
    Integer(n, _) => n
    Real(x, _) if explicit => {
      let n = @math.trunc(x)
      guard n >= -2147483648.0 && n <= 2147483647.0 else {
        raise Invalid(span, "integer outside supported range")
      }
      n.to_int()
    }
    Boolean(b) if explicit => if b { 1 } else { 0 }
    Bits(n, w) if explicit => bits_to_integer(n, w.unwrap_or(1), target, span)
    _ => raise Invalid(span, "expected a compatible integer value")
  }
}

///|
pub fn EvalValue::compare_values(
  self : EvalValue,
  other : EvalValue,
  span : SourceRange,
) -> Int32 raise BuildError {
  match (self, other) {
    (Boolean(a), Boolean(b)) => a.compare(b)
    (Bits(a, _), Bits(b, _)) => a.compare(b)
    (Bits(a, _), Integer(n, _)) => a.compare_int(n)
    (Integer(n, _), Bits(b, _)) => -b.compare_int(n)
    (Boolean(a), Bits(b, _)) => -b.compare_int(if a { 1 } else { 0 })
    (Bits(a, _), Boolean(b)) => a.compare_int(if b { 1 } else { 0 })
    (Duration(a), Duration(b)) => a.compare_time(b, span)
    (Integer(_, _) | Real(_, _), Integer(_, _) | Real(_, _)) =>
      self.real(span).compare(other.real(span))
    _ => raise Invalid(span, "incompatible operands for comparison")
  }
}

///|
pub fn EvalValue::bit_pattern(
  self : EvalValue,
  span : SourceRange,
) -> (@bigint.BigInt, Int32) raise BuildError {
  match self {
    Bits(n, w) => (n, w.unwrap_or(1))
    Integer(n, ty) => {
      let width = match ty {
        Int(w) | UInt(w) => w.unwrap_or(32)
        _ => raise Invalid(span, "expected an integer")
      }
      guard width <= 32 else {
        raise Invalid(span, "integer bit operations require at most 32 bits")
      }
      let value = @bigint.BigInt::from_int(n)
      (if n < 0 { (1N << width) + value } else { value }, width)
    }
    _ => raise Invalid(span, "expected bits or an integer")
  }
}

///|
pub fn EvalValue::with_bits(
  self : EvalValue,
  value : @bigint.BigInt,
  width : Int32,
  span : SourceRange,
) -> EvalValue raise BuildError {
  if self is Bits(_, size) {
    return Bits(value, size)
  }
  let ty = self.ty()
  Integer(bits_to_integer(value, width, ty, span), ty)
}

///|
/// For a signed integer the highest bit has a negative weight.
fn bits_to_integer(
  value : @bigint.BigInt,
  width : Int32,
  ty : Type,
  span : SourceRange,
) -> Int32 raise BuildError {
  let n = if ty is Int(_) && value.bit_length() == width {
    value - (1N << width)
  } else {
    value
  }
  guard n >= -2147483648N && n <= 2147483647N else {
    raise Invalid(span, "integer outside supported range")
  }
  n.to_int()
}

///|
pub fn EvalValue::index(
  self : EvalValue,
  position : EvalValue,
  base : SourceRange,
  span : SourceRange,
) -> EvalValue raise BuildError {
  ignore(index_type(self.ty(), position.ty(), span))
  let (bits, width) = self.bit_pattern(base)
  let index = position.integer(span)
  guard index >= -width && index < width else {
    raise Invalid(span, "bit index out of bounds")
  }
  Bits((bits >> (if index < 0 { index + width } else { index })) & 1N, None)
}

///|
pub fn EvalValue::negative(
  self : EvalValue,
  span : SourceRange,
) -> EvalValue raise BuildError {
  let expr = self.numeric(span).negative(span)
  if self is Symbolic(_, _) {
    Symbolic(expr, self.ty())
  } else {
    EvalValue::fold(expr, self.ty(), span)
  }
}

///|
pub fn EvalValue::arithmetic(
  self : EvalValue,
  op : @builder.ArithmeticOp,
  other : EvalValue,
  span : SourceRange,
) -> EvalValue raise BuildError {
  guard arithmetic_type(op, self.ty(), other.ty()) is Some(ty) else {
    raise Invalid(span, "incompatible operands for arithmetic")
  }
  let expr = self.numeric(span).binary(op, other.numeric(span), span)
  if self is Symbolic(_, _) || other is Symbolic(_, _) {
    Symbolic(expr, ty)
  } else {
    EvalValue::fold(expr, ty, span)
  }
}

///|
pub fn eval_builtin(
  name : StringView,
  args : Array[EvalValue],
  span : SourceRange,
) -> EvalValue raise BuildError {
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
      a.arithmetic(Pow, Real(b.to_double(), None), span)
    ("pow", [a, b]) => a.arithmetic(Pow, b, span)
    ("mod", [a, b]) => {
      if a is Integer(_, _) && b is Integer(_, _) {
        return a.arithmetic(Mod, b, span)
      }
      let x = a.real(span)
      let y = b.real(span)
      guard y != 0.0 else { raise Invalid(span, "division by zero") }
      let n = x - @math.trunc(x / y) * y
      guard n.is_finite() else {
        raise Invalid(span, "numeric expression must be finite")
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
        raise Invalid(span, "unknown math function '\{name}'")
      }
      let expr = @builder.NumericExpr::Function(span, f, arg.numeric(span))
      if arg is Symbolic(_, _) {
        Symbolic(expr, result)
      } else {
        EvalValue::fold(expr, result, span)
      }
    }
    _ => raise Invalid(span, "invalid arguments for '\{name}'")
  }
}
