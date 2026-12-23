///|
/// Keep bit widths for casts and bitwise operations. Gate arguments that
/// depend on an input or a gate parameter must wait for parameter binding.
priv enum EvalValue {
  Integer(Int32, @semantic.Type)
  Real(Double, Int32?)
  Boolean(Bool)
  Bits(@bigint.BigInt, Int32?)
  Duration(@builder.TimeValue)
  Symbolic(@builder.NumericExpr, @semantic.Type)
}

///|
fn EvalValue::ty(self : EvalValue) -> @semantic.Type {
  match self {
    Integer(_, ty) | Symbolic(_, ty) => ty
    Real(_, width) => Float(width)
    Boolean(_) => Bool
    Bits(_, width) => Bit(width)
    Duration(_) => Duration
  }
}

///|
fn EvalValue::integer(
  self : EvalValue,
  span : Span,
) -> Int32 raise @builder.BuildError {
  guard self is Integer(n, _) else {
    raise span.build_error("expected a constant integer")
  }
  n
}

///|
fn EvalValue::real(
  self : EvalValue,
  span : Span,
) -> Double raise @builder.BuildError {
  match self {
    Integer(n, _) => n.to_double()
    Real(n, _) => n
    _ => raise span.build_error("expected a constant number")
  }
}

///|
fn EvalValue::truth(
  self : EvalValue,
  span : Span,
) -> Bool raise @builder.BuildError {
  match self {
    Boolean(b) => b
    Integer(i, _) => i != 0
    Bits(n, _) => n != 0N
    Real(x, _) => x != 0.0
    _ => raise span.build_error("expected a constant condition")
  }
}

///|
fn EvalValue::numeric(
  self : EvalValue,
  span : Span,
) -> @builder.NumericExpr raise @builder.BuildError {
  match self {
    Duration(t) => Time(t, span.source_range())
    Symbolic(expr, _) => expr
    Integer(_, _) | Real(_, _) =>
      Fixed({
        value: @circuit.ParamExpr::constant(self.real(span)),
        integer: self is Integer(_, _),
      })
    _ => raise span.build_error("expected a numeric expression")
  }
}

///|
/// Reuse the arithmetic and duration checks used by gate expressions.
fn EvalValue::fold(
  expr : @builder.NumericExpr,
  ty : @semantic.Type,
  span : Span,
) -> EvalValue raise @builder.BuildError {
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
fn EvalValue::coerce(
  self : EvalValue,
  target : @semantic.Type,
  span : Span,
) -> EvalValue raise @builder.BuildError {
  match (self, target) {
    (Symbolic(_, _), Float(_) | Angle(_)) | (Real(_, _), Angle(_)) =>
      Symbolic(self.numeric(span), target)
    _ => self.convert(target, span)
  }
}

///|
fn EvalValue::convert(
  self : EvalValue,
  target : @semantic.Type,
  span : Span,
  explicit~ : Bool = false,
) -> EvalValue raise @builder.BuildError {
  if explicit && !self.ty().can_cast_to(target) {
    raise span.build_error("invalid cast between these types")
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
        raise span.build_error("constant does not fit its integer type")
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
            raise span.build_error("constant exceeds float[32] range")
          }
          Real(rounded, w)
        }
        _ => raise span.build_error("unsupported floating-point precision")
      }
    }
    _ => raise span.build_error("incompatible constant type")
  }
}

///|
fn EvalValue::to_integer(
  self : EvalValue,
  target : @semantic.Type,
  span : Span,
  explicit : Bool,
) -> Int32 raise @builder.BuildError {
  match self {
    Integer(n, _) => n
    Real(x, _) if explicit => {
      let n = @math.trunc(x)
      guard n >= -2147483648.0 && n <= 2147483647.0 else {
        raise span.build_error("integer outside supported range")
      }
      n.to_int()
    }
    Boolean(b) if explicit => if b { 1 } else { 0 }
    Bits(n, w) if explicit => bits_to_integer(n, w.unwrap_or(1), target, span)
    _ => raise span.build_error("expected a compatible integer value")
  }
}

///|
fn EvalValue::compare_values(
  self : EvalValue,
  other : EvalValue,
  op : Spanned[BinaryOp],
) -> EvalValue raise @builder.BuildError {
  let order = match (self, other) {
    (Boolean(a), Boolean(b)) => a.compare(b)
    (Bits(a, _), Bits(b, _)) => a.compare(b)
    (Bits(a, _), Integer(n, _)) => a.compare_int(n)
    (Integer(n, _), Bits(b, _)) => -b.compare_int(n)
    (Boolean(a), Bits(b, _)) => -b.compare_int(if a { 1 } else { 0 })
    (Bits(a, _), Boolean(b)) => a.compare_int(if b { 1 } else { 0 })
    (Duration(a), Duration(b)) => a.compare_time(b, op.span.source_range())
    (Integer(_, _) | Real(_, _), Integer(_, _) | Real(_, _)) =>
      self.real(op.span).compare(other.real(op.span))
    _ => raise op.span.build_error("incompatible operands for comparison")
  }
  Boolean(
    match op.value {
      Equal => order == 0
      NotEqual => order != 0
      Less => order < 0
      LessEqual => order <= 0
      Greater => order > 0
      GreaterEqual => order >= 0
      _ => raise op.span.build_error("expected a comparison")
    },
  )
}

///|
fn EvalValue::bit_pattern(
  self : EvalValue,
  span : Span,
) -> (@bigint.BigInt, Int32) raise @builder.BuildError {
  match self {
    Bits(n, w) => (n, w.unwrap_or(1))
    Integer(n, ty) => {
      let width = match ty {
        Int(w) | UInt(w) => w.unwrap_or(32)
        _ => raise span.build_error("expected an integer")
      }
      guard width <= 32 else {
        raise span.build_error("integer bit operations require at most 32 bits")
      }
      let value = @bigint.BigInt::from_int(n)
      (if n < 0 { (1N << width) + value } else { value }, width)
    }
    _ => raise span.build_error("expected bits or an integer")
  }
}

///|
/// Keep the left operand's width. Bits shifted past either end are discarded.
fn EvalValue::bitwise(
  self : EvalValue,
  op : BinaryOp,
  other : EvalValue,
  span : Span,
) -> EvalValue raise @builder.BuildError {
  let (a, w) = self.bit_pattern(span)
  let value = match op {
    ShiftLeft | ShiftRight => {
      let count = other.integer(span)
      guard count >= 0 else { raise span.build_error("negative shift count") }
      if count >= w {
        0N
      } else if op is ShiftRight {
        a >> count
      } else {
        (a << count) & ((1N << w) - 1N)
      }
    }
    _ => {
      let (b, _) = other.bit_pattern(span)
      match op {
        BitAnd => a & b
        BitOr => a | b
        BitXor => a ^ b
        _ => raise span.build_error("expected a bitwise operator")
      }
    }
  }
  self.with_bits(value, w, span)
}

///|
fn EvalValue::with_bits(
  self : EvalValue,
  value : @bigint.BigInt,
  width : Int32,
  span : Span,
) -> EvalValue raise @builder.BuildError {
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
  ty : @semantic.Type,
  span : Span,
) -> Int32 raise @builder.BuildError {
  let n = if ty is Int(_) && value.bit_length() == width {
    value - (1N << width)
  } else {
    value
  }
  guard n >= -2147483648N && n <= 2147483647N else {
    raise span.build_error("integer outside supported range")
  }
  n.to_int()
}

///|
fn EvalValue::unary(
  self : EvalValue,
  op : Spanned[UnaryOp],
) -> EvalValue raise @builder.BuildError {
  let ty = unary_type(op, self.ty())
  match op.value {
    LogicalNot => Boolean(!self.truth(op.span))
    BitNot => {
      let (bits, w) = self.bit_pattern(op.span)
      self.with_bits(bits ^ ((1N << w) - 1N), w, op.span)
    }
    Neg => {
      let expr = self.numeric(op.span).negative(op.span.source_range())
      if self is Symbolic(_, _) {
        Symbolic(expr, ty)
      } else {
        EvalValue::fold(expr, ty, op.span)
      }
    }
  }
}

///|
fn EvalValue::index(
  self : EvalValue,
  position : EvalValue,
  base : Span,
  span : Span,
) -> EvalValue raise @builder.BuildError {
  ignore(index_type(self.ty(), position.ty(), span))
  let (bits, width) = self.bit_pattern(base)
  let index = position.integer(span)
  guard index >= -width && index < width else {
    raise span.build_error("bit index out of bounds")
  }
  Bits((bits >> (if index < 0 { index + width } else { index })) & 1N, None)
}

///|
fn EvalValue::binary(
  self : EvalValue,
  op : Spanned[BinaryOp],
  other : EvalValue,
) -> EvalValue raise @builder.BuildError {
  let ty = binary_type(op, self.ty(), other.ty())
  match op.value {
    LogicalAnd => Boolean(self.truth(op.span) && other.truth(op.span))
    LogicalOr => Boolean(self.truth(op.span) || other.truth(op.span))
    Equal | NotEqual | Less | LessEqual | Greater | GreaterEqual =>
      self.compare_values(other, op)
    BitAnd | BitOr | BitXor | ShiftLeft | ShiftRight =>
      self.bitwise(op.value, other, op.span)
    _ => {
      let expr = self
        .numeric(op.span)
        .binary(
          arithmetic_op(op),
          other.numeric(op.span),
          op.span.source_range(),
        )
      if self is Symbolic(_, _) || other is Symbolic(_, _) {
        Symbolic(expr, ty)
      } else {
        EvalValue::fold(expr, ty, op.span)
      }
    }
  }
}
