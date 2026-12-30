///|
using @builder {type SourceRange, type BuildError}

///|
/// Keep bit widths for casts and bitwise operations. Gate arguments that
/// depend on an input or a gate parameter must wait for parameter binding.
pub(all) enum EvalValue {
  Integer(@bigint.BigInt, Type)
  Complex(@maths.Complex, Int32?)
  Angle(@bigint.BigInt, Int32?)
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
    Complex(_, width) => Complex(width)
    Angle(_, width) => Angle(width)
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
  guard n >= -2147483648N && n <= 2147483647N else {
    raise Invalid(span, "integer outside supported range")
  }
  n.to_int()
}

///|
fn EvalValue::real(
  self : EvalValue,
  span : SourceRange,
) -> Double raise BuildError {
  match self {
    Integer(n, _) => {
      let x = n.to_double()
      guard x.is_finite() else {
        raise Invalid(span, "integer exceeds float range")
      }
      x
    }
    Angle(bits, w) =>
      @math.scalbn(bits.to_double(), -w.unwrap_or(64)) * (2 * @math.PI)
    Boolean(b) => if b { 1.0 } else { 0.0 }
    Bits(n, None) => n.to_double()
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
    Integer(i, _) | Angle(i, _) => i != 0N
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
    Integer(_, _) | Real(_, _) | Angle(_, _) =>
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
  EvalValue::Real(value, None).convert(ty, span)
}

///|
pub fn EvalValue::convert(
  self : EvalValue,
  target : Type,
  span : SourceRange,
  explicit~ : Bool = false,
) -> EvalValue raise BuildError {
  let ty = self.ty()
  if explicit {
    guard ty.can_cast_to(target) else {
      raise Invalid(span, "invalid cast between these types")
    }
  } else if !ty.can_assign_to(target) {
    raise Invalid(span, "incompatible constant type")
  }
  if ty == target {
    return self
  }
  match (self, target) {
    (Symbolic(expr, _), Float(_) | Angle(_)) => Symbolic(expr, target)
    (_, Bool) => Boolean(self.truth(span))
    (Boolean(b), Bit(w)) => Bits(if b { 1N } else { 0N }, w)
    (Integer(n, _), Bit(None)) if !explicit =>
      Bits(if n == 0N { 0N } else { 1N }, None)
    (_, Bit(w)) => Bits(self.bit_pattern(span).0, w)
    (_, Int(_) | UInt(_)) => {
      let n = self.to_integer(span)
      if explicit && target is (Int(Some(width)) | UInt(Some(width))) {
        return Integer(integer_bits(n, width, target), target)
      }
      guard target.fits_integer(n) else {
        raise Invalid(span, "constant does not fit its integer type")
      }
      Integer(n, target)
    }
    (_, Float(w)) => Real(rounded(self.real(span), w, span), w)
    (_, Complex(w)) => complex_value(self.complex_number(span), w, span)
    (Angle(bits, old), Angle(w)) => Angle(resize_angle(bits, old, w), w)
    (Bits(bits, _), Angle(w)) => Angle(bits, w)
    (Real(x, precision), Angle(w)) => {
      let tau = rounded(2 * @math.PI, precision, span)
      Angle(angle_bits(x, tau, w.unwrap_or(64)), w)
    }
    _ => raise Invalid(span, "incompatible constant type")
  }
}

///|
fn rounded(
  x : Double,
  width : Int32?,
  span : SourceRange,
) -> Double raise BuildError {
  guard x.is_finite() else {
    raise Invalid(span, "numeric expression must be finite")
  }
  if width != Some(32) {
    return x
  }
  let value = Float::from_double(x).to_double()
  guard value.is_finite() else {
    raise Invalid(span, "constant exceeds float[32] range")
  }
  value
}

///|
fn EvalValue::to_integer(
  self : EvalValue,
  span : SourceRange,
) -> @bigint.BigInt raise BuildError {
  match self {
    Integer(n, _) | Bits(n, _) => n
    Boolean(b) => if b { 1N } else { 0N }
    Real(x, _) => {
      let n = @math.trunc(x)
      if n.abs() < 9223372036854775808.0 {
        return @bigint.BigInt::from_int64(n.to_int64())
      }
      // A large double stores 53 significant bits. Shift those bits back
      // into place after converting them to an integer.
      let exponent = (n.abs().reinterpret_as_uint64() >> 52).to_int() - 1023
      let shift = exponent - 52
      @bigint.BigInt::from_int64(@math.scalbn(n, -shift).to_int64()) << shift
    }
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
    (Bits(a, _), Integer(b, _)) | (Integer(a, _), Bits(b, _)) => a.compare(b)
    (Integer(a, left), Integer(b, right)) => {
      guard arithmetic_type(Add, left, right) is Some(ty) else {
        raise Invalid(span, "incompatible integer types")
      }
      promoted(a, ty).compare(promoted(b, ty))
    }
    (Angle(a, x), Angle(b, y)) =>
      resize_angle(a, x, None).compare(resize_angle(b, y, None))
    (Complex(_, _), _) | (_, Complex(_, _)) =>
      if self.complex_number(span) == other.complex_number(span) {
        0
      } else {
        1
      }
    (Boolean(a), Bits(b, _)) => -b.compare_int(if a { 1 } else { 0 })
    (Bits(a, _), Boolean(b)) => a.compare_int(if b { 1 } else { 0 })
    (Duration(a), Duration(b)) => a.compare_time(b, span)
    (Real(_, _), Integer(_, _) | Real(_, _)) | (Integer(_, _), Real(_, _)) =>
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
    Angle(bits, Some(w)) => (bits, w)
    Integer(n, Int(Some(w)) | UInt(Some(w))) =>
      (if n < 0N { (1N << w) + n } else { n }, w)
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
  match self {
    Bits(_, size) => Bits(value, size)
    Angle(_, size) => Angle(value, size)
    Integer(_, ty) => Integer(integer_bits(value, width, ty), ty)
    _ => raise Invalid(span, "expected a bit sequence")
  }
}

///|
/// Keep the low bits and interpret the high bit as a sign for signed integers.
fn integer_bits(n : @bigint.BigInt, width : Int32, ty : Type) -> @bigint.BigInt {
  let modulus = 1N << width
  let bits = n & (modulus - 1N)
  if ty is Int(_) && bits.bit_length() == width {
    bits - modulus
  } else {
    bits
  }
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
  match self {
    Integer(n, ty) => return integer_result(-n, ty, span)
    Angle(n, w) => return Angle(-n & ((1N << w.unwrap_or(64)) - 1N), w)
    Complex(z, w) => return Complex(-z, w)
    _ => ()
  }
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
  if self is Integer(a, _) && other is Integer(b, _) {
    return integer_result(integer_arithmetic(op, a, b, ty, span), ty, span)
  }
  if ty is Complex(w) {
    return complex_arithmetic(
      op,
      self.complex_number(span),
      other.complex_number(span),
      w,
      span,
    )
  }
  if ty is (Angle(_) | UInt(_)) &&
    !(self is Symbolic(_, _) || other is Symbolic(_, _)) {
    return angle_arithmetic(op, self, other, ty, span)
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
      guard distance is Integer(count, _) else {
        raise Invalid(span, "expected an integer rotation")
      }
      let n = (count % @bigint.BigInt::from_int(width)).to_int()
      let shift = if name == "rotl" { n } else { -n }
      let left = if shift < 0 { shift + width } else { shift }
      let result = ((bits << left) & ((1N << width) - 1N)) |
        (bits >> (width - left))
      arg.with_bits(result, width, span)
    }
    ("pow", [a, Integer(b, _)]) if b < 0N =>
      a.arithmetic(Pow, Real(b.to_double(), None), span)
    ("pow", [a, b]) => a.arithmetic(Pow, b, span)
    ("mod", [a, b]) => {
      if a is Integer(_, _) && b is Integer(_, _) {
        return a.arithmetic(Mod, b, span)
      }
      let x = a.real(span)
      let y = b.real(span)
      guard y != 0.0 else { raise Invalid(span, "division by zero") }
      let n = x % y
      guard n.is_finite() else {
        raise Invalid(span, "numeric expression must be finite")
      }
      EvalValue::Real(n, None).convert(result, span)
    }
    ("popcount", [arg]) => {
      let (bits, _) = arg.bit_pattern(span)
      let mut count = 0
      for byte in bits.to_octets() {
        count += byte.popcnt()
      }
      Integer(@bigint.BigInt::from_int(count), UInt(None))
    }
    ("sqrt", [Complex(z, w)]) => complex_value(complex_sqrt(z), w, span)
    ("exp", [Complex(z, w)]) => complex_value(complex_exp(z), w, span)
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

///|
/// Convert both operands to the common unsigned type before division or comparison.
fn promoted(n : @bigint.BigInt, ty : Type) -> @bigint.BigInt {
  match ty {
    UInt(w) if !ty.fits_integer(n) => integer_bits(n, w.unwrap_or(32), ty)
    _ => n
  }
}

///|
fn integer_result(
  n : @bigint.BigInt,
  ty : Type,
  span : SourceRange,
) -> EvalValue raise BuildError {
  let value = promoted(n, ty)
  guard ty.fits_integer(value) else {
    raise Invalid(span, "constant does not fit its integer type")
  }
  Integer(value, ty)
}

///|
fn integer_arithmetic(
  op : @builder.ArithmeticOp,
  left : @bigint.BigInt,
  right : @bigint.BigInt,
  ty : Type,
  span : SourceRange,
) -> @bigint.BigInt raise BuildError {
  let a = promoted(left, ty)
  let b = promoted(right, ty)
  match op {
    Add => a + b
    Sub => a - b
    Mul => a * b
    Div | Mod if b == 0N => raise Invalid(span, "division by zero")
    Div => a / b
    Mod => a % b
    Pow => {
      guard right >= 0N else {
        raise Invalid(span, "negative integer exponent")
      }
      if ty is UInt(w) {
        a.pow(b, modulus=1N << w.unwrap_or(32))
      } else {
        // Reject oversized powers before allocating their digits.
        let bits = a.abs().bit_length() - 1
        if bits > 0 && b.compare_int(MaxIntegerBits / bits) > 0 {
          raise Invalid(span, "integer power is too large")
        }
        a.pow(b)
      }
    }
  }
}

///|
/// One turn fills the whole bit range. Round halfway values to an even count.
fn angle_bits(x : Double, tau : Double, width : Int32) -> @bigint.BigInt {
  let scaled = @math.scalbn(x.abs() % tau / tau, width)
  let whole = @math.floor(scaled)
  let fraction = scaled - whole
  let bits = @bigint.BigInt::from_uint64(whole.to_uint64())
  let rounded = if fraction > 0.5 || (fraction == 0.5 && (bits & 1N) != 0N) {
    bits + 1N
  } else {
    bits
  }
  (if x < 0 { -rounded } else { rounded }) & ((1N << width) - 1N)
}

///|
/// Narrowing an angle discards the least significant bits.
fn resize_angle(
  bits : @bigint.BigInt,
  from : Int32?,
  to : Int32?,
) -> @bigint.BigInt {
  let shift = to.unwrap_or(64) - from.unwrap_or(64)
  if shift < 0 {
    bits >> -shift
  } else {
    bits << shift
  }
}

///|
fn angle_arithmetic(
  op : @builder.ArithmeticOp,
  lhs : EvalValue,
  rhs : EvalValue,
  ty : Type,
  span : SourceRange,
) -> EvalValue raise BuildError {
  let width = match ty {
    Angle(w) | UInt(w) => w
    _ => raise Invalid(span, "invalid angle result")
  }
  fn units(value : EvalValue) -> @bigint.BigInt raise BuildError {
    match value {
      Angle(n, w) => resize_angle(n, w, width)
      Integer(n, _) => n
      _ => raise Invalid(span, "expected an angle or unsigned integer")
    }
  }
  let unsigned = Type::UInt(Some(width.unwrap_or(64)))
  let n = promoted(
    integer_arithmetic(op, units(lhs), units(rhs), unsigned, span),
    unsigned,
  )
  if ty is Angle(_) {
    Angle(n, width)
  } else {
    Integer(n, ty)
  }
}

///|
fn EvalValue::complex_number(
  self : EvalValue,
  span : SourceRange,
) -> @maths.Complex raise BuildError {
  match self {
    Complex(z, _) => z
    _ => @maths.Complex::from_real(self.real(span))
  }
}

///|
fn complex_value(
  z : @maths.Complex,
  w : Int32?,
  span : SourceRange,
) -> EvalValue raise BuildError {
  Complex(
    @maths.Complex::new(rounded(z.re, w, span), rounded(z.im, w, span)),
    w,
  )
}

///|
fn complex_exp(z : @maths.Complex) -> @maths.Complex {
  @maths.Complex::exp_i(z.im).scale(@math.exp(z.re))
}

///|
/// Compute the larger component first to avoid subtracting nearly equal values.
fn complex_sqrt(z : @maths.Complex) -> @maths.Complex {
  if z == @maths.Complex::zero() {
    return z
  }
  let t = (@math.hypot(z.re, z.im) * 0.5 + z.re.abs() * 0.5).sqrt()
  if z.re >= 0 {
    @maths.Complex::new(t, z.im / (2 * t))
  } else {
    @maths.Complex::new(z.im.abs() / (2 * t), if z.im < 0 { -t } else { t })
  }
}

///|
fn complex_arithmetic(
  op : @builder.ArithmeticOp,
  a : @maths.Complex,
  b : @maths.Complex,
  width : Int32?,
  span : SourceRange,
) -> EvalValue raise BuildError {
  let z = match op {
    Add => a + b
    Sub => a - b
    Mul => a * b
    Div => {
      let scale = b.re.abs().max(b.im.abs())
      guard scale != 0.0 else { raise Invalid(span, "division by zero") }
      let d = @maths.Complex::new(b.re / scale, b.im / scale)
      (@maths.Complex::new(a.re / scale, a.im / scale) * d.conj()).scale(
        1 / d.abs_squared(),
      )
    }
    Pow if b == @maths.Complex::zero() => @maths.Complex::one()
    Pow if a == @maths.Complex::zero() && b.re > 0 => a
    Pow => {
      let log = @maths.Complex::new(
        @math.ln(@math.hypot(a.re, a.im)),
        @math.atan2(a.im, a.re),
      )
      complex_exp(b * log)
    }
    Mod => raise Invalid(span, "complex remainder is undefined")
  }
  complex_value(z, width, span)
}
