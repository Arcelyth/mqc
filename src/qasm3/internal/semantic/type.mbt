///|
pub const MaxIntegerBits : Int32 = 65536

///|
/// A width is present only when the program specifies one.
///
/// Array types distinguish between statically sized arrays and references
/// to arrays whose shape may be partially or dynamically known.
#derive(Eq)
pub(all) enum Type {
  Bool
  Bit(Int32?)
  Int(Int32?)
  UInt(Int32?)
  Float(Int32?)
  Angle(Int32?)
  Complex(Int32?)
  Duration
  Stretch
  Qubit(Int32?)
  ArrayType(Type, ReadOnlyArray[Int32])
  ArrayRef(Type, Shape, mutable~ : Bool)
  Void
}

///|
#derive(Eq)
pub(all) enum Shape {
  Sizes(ReadOnlyArray[Int32])
  Rank(Int32)
}

///|
/// Check whether a value can be promoted to the target width.
fn widens(source : Int32?, target : Int32?) -> Bool {
  match (source, target) {
    (_, None) => true
    (Some(a), Some(b)) => a <= b
    _ => false
  }
}

///|
/// Check promotions that do not require a cast in the source.
pub fn Type::can_promote_to(self : Type, target : Type) -> Bool {
  match (self, target) {
    (Bool, Bit(None))
    | (Bit(None), Bool)
    | (Bool | Bit(None), Int(_) | UInt(_) | Float(_) | Complex(_))
    | (Int(_) | UInt(_), Float(_) | Complex(_)) => true
    (Int(a), Int(b))
    | (UInt(a), UInt(b))
    | (Float(a), Float(b) | Complex(b))
    | (Complex(a), Complex(b))
    | (Angle(a), Angle(b)) => widens(a, b)
    (UInt(Some(a)), Int(Some(b))) => a < b
    _ => self == target
  }
}

///|
pub fn Type::can_assign_to(self : Type, target : Type) -> Bool {
  match (self, target) {
    (Qubit(_) | Void | Stretch | ArrayRef(_, _, ..), _) => false
    (Int(_) | UInt(_), Bool | Bit(None)) => true
    (Bit(a), Bit(b)) => a.unwrap_or(1) == b.unwrap_or(1)
    (Int(_) | UInt(_), Int(_) | UInt(_))
    | (Float(_), Float(_) | Complex(_) | Angle(_))
    | (Complex(_), Complex(_))
    | (Angle(_), Angle(_)) => true
    _ => self.can_promote_to(target)
  }
}

///|
pub fn Type::can_cast_to(self : Type, target : Type) -> Bool {
  match (self, target) {
    (
      Bool
      | Int(_)
      | UInt(_)
      | Float(_),
      Bool
      | Int(_)
      | UInt(_)
      | Float(_)
      | Complex(_),
    )
    | (Complex(_), Complex(_))
    | (Float(_), Angle(_))
    | (Angle(_), Bool | Angle(_))
    | (Bit(_), Bool) => true
    (Bool, Bit(_)) => true
    (Bit(a), Bit(b)) => a.unwrap_or(1) == b.unwrap_or(1)
    (Bit(w), Int(Some(n)) | UInt(Some(n)) | Angle(Some(n)))
    | (Int(Some(n)) | UInt(Some(n)) | Angle(Some(n)), Bit(w)) =>
      w.unwrap_or(1) == n
    _ => false
  }
}

///|
/// Check an initializer or loop value before converting it.
pub fn Type::fits_integer(self : Type, value : @bigint.BigInt) -> Bool {
  match self {
    Int(None) => value.bit_length() <= MaxIntegerBits
    Int(Some(width)) => {
      let magnitude = if value < 0N { -value - 1N } else { value }
      magnitude.bit_length() < width
    }
    UInt(None) => value >= 0N && value.bit_length() <= 32
    UInt(Some(width)) => value >= 0N && value.bit_length() <= width
    _ => false
  }
}

///|
fn wider_width(a : Int32?, b : Int32?) -> Int32? {
  match (a, b) {
    (Some(x), Some(y)) => Some(x.max(y))
    _ => None
  }
}

///|
fn numeric_type(a : Type, b : Type) -> Type? {
  match (a, b) {
    (Int(x), Int(y)) => Some(Int(wider_width(x, y)))
    (UInt(x), UInt(y)) => Some(UInt(wider_width(x, y)))
    (Int(s), UInt(u)) | (UInt(u), Int(s)) =>
      if s.unwrap_or(32) > u.unwrap_or(32) {
        Some(Int(s))
      } else {
        Some(UInt(u))
      }
    (Float(x), Float(y)) => Some(Float(wider_width(x, y)))
    (Float(x), Int(_) | UInt(_)) | (Int(_) | UInt(_), Float(x)) =>
      Some(Float(x))
    (Complex(x), Complex(y) | Float(y)) | (Float(y), Complex(x)) =>
      Some(Complex(wider_width(x, y)))
    (Complex(x), Int(_) | UInt(_)) | (Int(_) | UInt(_), Complex(x)) =>
      Some(Complex(x))
    _ => None
  }
}

///|
pub fn arithmetic_type(op : @builder.ArithmeticOp, a : Type, b : Type) -> Type? {
  match (op, a, b) {
    (Add | Sub, Duration, Duration)
    | (Mul | Div, Duration, Int(_) | UInt(_) | Float(_))
    | (Mul, Int(_) | UInt(_) | Float(_), Duration) => Some(Duration)
    (Div, Duration, Duration) => Some(Float(None))
    (Add | Sub, Angle(x), Angle(y)) => Some(Angle(wider_width(x, y)))
    (Mul | Div, Angle(x), UInt(y)) | (Mul, UInt(y), Angle(x)) if x == y =>
      Some(Angle(x))
    (Div, Angle(x), Angle(y)) if x == y => Some(UInt(x))
    // Represents unsized input angles as real gate parameters.
    (Add | Sub | Mul | Div, Angle(None), Float(_) | Int(_))
    | (Add | Sub | Mul | Div, Float(_) | Int(_), Angle(None)) =>
      Some(Float(None))
    (Mod, Int(_) | UInt(_), Int(_) | UInt(_)) => numeric_type(a, b)
    (Mod, _, _) => None
    _ => numeric_type(a, b)
  }
}

///|
pub fn comparable(a : Type, b : Type, equality~ : Bool) -> Bool {
  match (a, b) {
    (Bool, Bool) => equality
    (Bit(x), Bit(y)) => x.unwrap_or(1) == y.unwrap_or(1)
    (Bit(_), Int(_) | UInt(_)) | (Int(_) | UInt(_), Bit(_)) => equality
    (Bit(w), Bool) | (Bool, Bit(w)) => w.unwrap_or(1) == 1 && equality
    (Duration, Duration) | (Angle(_), Angle(_)) => true
    _ =>
      match numeric_type(a, b) {
        Some(Complex(_)) => equality
        Some(_) => true
        None => false
      }
  }
}

///|
pub fn index_type(
  base : Type,
  index : Type,
  span : SourceRange,
) -> Type raise BuildError {
  guard index is (Int(_) | UInt(_)) else {
    raise Invalid(span, "expected an integer index")
  }
  match base {
    Bit(Some(_)) | Int(Some(_)) | UInt(Some(_)) | Angle(Some(_)) => Bit(None)
    Qubit(Some(_)) => Qubit(None)
    ArrayRef(element, Rank(1), ..) => element
    ArrayRef(element, Rank(n), mutable~) =>
      ArrayRef(element, Rank(n - 1), mutable~)
    ArrayRef(element, Sizes(sizes), ..) if sizes.length() == 1 => element
    ArrayRef(element, Sizes(sizes), mutable~) =>
      ArrayRef(element, Sizes(ReadOnlyArray::from_array(sizes[1:])), mutable~)
    ArrayType(element, sizes) if sizes.length() == 1 => element
    ArrayType(element, sizes) if sizes.length() > 1 =>
      ArrayType(element, ReadOnlyArray::from_array(sizes[1:]))
    _ => raise Invalid(span, "cannot index this type")
  }
}

///|
pub fn call_type(
  name : StringView,
  args : Array[Type],
  span : SourceRange,
) -> Type raise BuildError {
  match (name, args) {
    ("sizeof", [ArrayRef(_, _, ..) | ArrayType(_, _)])
    | ("sizeof", [ArrayRef(_, _, ..) | ArrayType(_, _), Int(_) | UInt(_)]) =>
      UInt(None)
    (
      "rotl"
      | "rotr",
      [Bit(_) | UInt(Some(_)) | Angle(Some(_)) as value, Int(_) | UInt(_)],
    ) => value
    ("popcount", [Bit(_) | UInt(Some(_)) | Angle(Some(_))]) => UInt(None)
    ("sin" | "cos" | "tan", [Angle(_)]) => Float(None)
    ("exp" | "sqrt", [Complex(_) as ty]) => ty
    ("mod", [Int(_) | UInt(_) | Float(_) as a, Int(_) | UInt(_) | Float(_) as b]
    )
    | ("pow", [a, b]) => {
      guard numeric_type(a, b) is Some(result) else {
        raise Invalid(span, "expected numeric arguments")
      }
      result
    }
    (_, [Float(w)]) if @builder.math_function(name) is Some(_) => Float(w)
    (_, [Int(_) | UInt(_)]) if @builder.math_function(name) is Some(_) =>
      Float(None)
    _ => raise Invalid(span, "invalid arguments for '\{name}'")
  }
}

///|
pub fn concat_type(
  a : Type,
  b : Type,
  span : SourceRange,
) -> Type raise BuildError {
  fn total(x : Int32?, y : Int32?) -> Int32? raise BuildError {
    let l = x.unwrap_or(1)
    let r = y.unwrap_or(1)
    guard l <= 2147483647 - r else {
      raise Invalid(span, "concatenation is too large")
    }
    Some(l + r)
  }
  match (a, b) {
    (Bit(x), Bit(y)) => Bit(total(x, y))
    (Qubit(x), Qubit(y)) => Qubit(total(x, y))
    _ => raise Invalid(span, "cannot concatenate qubits and classical bits")
  }
}

///|
pub fn Type::can_borrow_as(self : Type, target : Type) -> Bool {
  guard target is ArrayRef(element, expected, mutable~) else { return false }
  let shape = match self {
    ArrayRef(ty, shape, mutable=access) if ty == element && (access || !mutable) =>
      shape
    _ => return false
  }
  match (shape, expected) {
    (Sizes(a), Sizes(b)) => a == b
    (Rank(a), Rank(b)) => a == b
    (Sizes(a), Rank(n)) | (Rank(n), Sizes(a)) => a.length() == n
  }
}

///|
pub fn check_array_argument(
  source : Type,
  target : Type,
  span : SourceRange,
) -> Unit raise BuildError {
  if source is ArrayRef(_, _, mutable=false) &&
    target is ArrayRef(_, _, mutable=true) {
    raise Invalid(span, "cannot pass a readonly array as mutable")
  }
  guard source.can_borrow_as(target) else {
    raise Invalid(span, "array element type or dimensions do not match")
  }
}
