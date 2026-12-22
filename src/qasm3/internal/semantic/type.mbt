///|
/// Represents the types used in semantic stage which has optional 
/// widths represent either an explicitly specified bit width or not.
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
    (Bool, Int(_) | UInt(_) | Float(_) | Complex(_))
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
    (Bool, Bit(w)) => w.unwrap_or(1) == 1
    (Bit(a), Bit(b)) => a.unwrap_or(1) == b.unwrap_or(1)
    (Bit(w), Int(Some(n)) | UInt(Some(n)) | Angle(Some(n)))
    | (Int(Some(n)) | UInt(Some(n)) | Angle(Some(n)), Bit(w)) =>
      w.unwrap_or(1) == n
    _ => false
  }
}

///|
/// Check a value from the current Int32 evaluator without truncating it.
pub fn Type::fits_integer(self : Type, value : Int32) -> Bool {
  match self {
    Int(None) => true
    Int(Some(width)) => {
      if width >= 32 {
        return true
      }
      let limit = 1 << (width - 1)
      value >= -limit && value < limit
    }
    UInt(None) => value >= 0
    UInt(Some(width)) => value >= 0 && (width >= 31 || value < 1 << width)
    _ => false
  }
}
