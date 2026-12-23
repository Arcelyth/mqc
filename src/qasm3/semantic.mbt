///|
fn resolve_type(
  ty : Spanned[Type],
  symbols : SymbolTable,
) -> @semantic.Type raise @builder.BuildError {
  fn size(expr : Spanned[Expr]) -> Int32 raise @builder.BuildError {
    let n = eval_const_expr(symbols, expr).integer(expr.span)
    guard n > 0 else {
      raise expr.span.build_error("type width or dimension must be positive")
    }
    n
  }

  fn dimensions(
    sizes : Array[Spanned[Expr]],
  ) -> ReadOnlyArray[Int32] raise @builder.BuildError {
    guard !sizes.is_empty() else {
      raise ty.span.build_error("expected at least one array dimension")
    }
    ReadOnlyArray::from_array(sizes.map(size))
  }

  fn element(base : Spanned[Type]) -> @semantic.Type raise @builder.BuildError {
    guard !(base.value
      is (Stretch
      | Qubit(_)
      | QReg(_)
      | ArrayType(_, _)
      | ArrayReference(_, _, _))) else {
      raise base.span.build_error("invalid classical array element type")
    }
    resolve_type(base, symbols)
  }

  match ty.value {
    Bit(w) | CReg(w) => Bit(w.map(size))
    Qubit(w) | QReg(w) => Qubit(w.map(size))
    Int(w) => Int(w.map(size))
    UInt(w) => UInt(w.map(size))
    Float(w) => Float(w.map(size))
    Angle(w) => Angle(w.map(size))
    Complex(None) => Complex(None)
    Complex(Some(base)) => {
      guard base.value is Float(w) else {
        raise base.span.build_error("complex components must be floats")
      }
      Complex(w.map(size))
    }
    Bool => Bool
    Duration => Duration
    Stretch => Stretch
    ArrayType(base, sizes) => {
      let elem = element(base)
      let shape = dimensions(sizes)
      if elem is Bit(None) && shape.length() == 1 {
        Bit(Some(shape[0]))
      } else {
        ArrayType(elem, shape)
      }
    }
    ArrayReference(access, base, dims) => {
      let elem = element(base)
      let shape : @semantic.Shape = match dims {
        Sizes(sizes) => Sizes(dimensions(sizes))
        Rank(rank) => Rank(size(rank))
      }
      ArrayRef(elem, shape, mutable=access is Mutable)
    }
  }
}

///|
/// Check an expression without computing its value.
fn expr_type(
  symbols : SymbolTable,
  expr : Spanned[Expr],
  depth~ : Int32 = 0,
) -> @semantic.Type raise @builder.BuildError {
  guard depth < 256 else {
    raise expr.span.build_error("expression is too deeply nested")
  }
  fn infer(e : Spanned[Expr]) -> @semantic.Type raise @builder.BuildError {
    expr_type(symbols, e, depth=depth + 1)
  }
  match expr.value {
    Literal(Integer(_)) => Int(None)
    Literal(Float(_)) => Float(None)
    Literal(Imaginary(_)) => Complex(None)
    Literal(Boolean(_)) => Bool
    Literal(Timing(_)) => Duration
    Literal(Bits(s)) => Bit(Some(s.replace_all(old="_", new="").length() - 2))
    HardwareQubit(_) => Qubit(None)
    Identifier(name) =>
      match symbols.resolve(name.to_owned()) {
        Some(Decl(Wires(r))) =>
          wire_type(r.kind, if r.scalar { None } else { Some(r.size) })
        Some(Decl(Alias(a))) | Some(Formal(Qubit(a))) => selection_type(a)
        Some(Index(_, ty)) => ty
        _ => eval_name(symbols, name, expr.span, false).ty()
      }
    Group(e) => infer(e)
    Unary(op, e) => unary_type(op, infer(e))
    Binary(op, a, b) => binary_type(op, infer(a), infer(b))
    Cast(ty, arg) => {
      let target = resolve_type(ty, symbols)
      guard infer(arg).can_cast_to(target) else {
        raise expr.span.build_error("invalid cast between these types")
      }
      target
    }
    Index(base, { value: Items([Single(i)]), .. }) =>
      index_type(infer(base), infer(i), i.span)
    Call(name, args) => {
      let types = args.value.map(infer)
      guard symbols.resolve(name.value.to_owned())
        is Some(Routine(_, params, result, _)) else {
        return call_type(name.value, types, expr.span)
      }
      guard types.length() == params.length() else {
        raise name.span.build_error(
          "expected \{params.length()} arguments for '\{name.value}'",
        )
      }
      for i, ty in types {
        guard ty == params[i] || ty.can_assign_to(params[i]) else {
          raise args.value[i].span.build_error(
            "incompatible subroutine argument type",
          )
        }
      }
      result
    }
    _ => raise expr.span.build_error("unsupported expression type")
  }
}

///|
fn wire_type(kind : @builder.WireKind, width : Int32?) -> @semantic.Type {
  match kind {
    Quantum => Qubit(width)
    Classical => Bit(width)
  }
}

///|
fn selection_type(wires : @builder.Selection) -> @semantic.Type {
  wire_type(
    wires.kind(),
    if wires is Single(_, _) {
      None
    } else {
      Some(wires.width())
    },
  )
}

///|
fn unary_type(
  op : Spanned[UnaryOp],
  operand : @semantic.Type,
) -> @semantic.Type raise @builder.BuildError {
  match (op.value, operand) {
    (LogicalNot, Bool | Bit(_)) => Bool
    (Neg, Int(_) | UInt(_) | Float(_) | Complex(_) | Angle(_) | Duration) =>
      operand
    (BitNot, Bit(_) | UInt(Some(_)) | Angle(Some(_))) => operand
    _ => raise op.span.build_error("invalid operand for unary operator")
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
fn numeric_type(a : @semantic.Type, b : @semantic.Type) -> @semantic.Type? {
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
fn arithmetic_type(
  op : BinaryOp,
  a : @semantic.Type,
  b : @semantic.Type,
) -> @semantic.Type? {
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
fn comparable(op : BinaryOp, a : @semantic.Type, b : @semantic.Type) -> Bool {
  match (a, b) {
    (Bool, Bool) => op is (Equal | NotEqual)
    (Bit(x), Bit(y)) => x.unwrap_or(1) == y.unwrap_or(1)
    (Bit(_), Int(_) | UInt(_)) | (Int(_) | UInt(_), Bit(_)) =>
      op is (Equal | NotEqual)
    (Bit(w), Bool) | (Bool, Bit(w)) =>
      w.unwrap_or(1) == 1 && op is (Equal | NotEqual)
    (Duration, Duration) | (Angle(_), Angle(_)) => true
    _ =>
      match numeric_type(a, b) {
        Some(Complex(_)) => op is (Equal | NotEqual)
        Some(_) => true
        None => false
      }
  }
}

///|
fn binary_type(
  op : Spanned[BinaryOp],
  a : @semantic.Type,
  b : @semantic.Type,
) -> @semantic.Type raise @builder.BuildError {
  match op.value {
    LogicalAnd | LogicalOr => {
      guard a is (Bool | Bit(_)) && b is (Bool | Bit(_)) else {
        raise op.span.build_error(
          "logical operators require Boolean or bit operands",
        )
      }
      Bool
    }
    Equal | NotEqual | Less | LessEqual | Greater | GreaterEqual => {
      guard comparable(op.value, a, b) else {
        raise op.span.build_error("incompatible operands for comparison")
      }
      Bool
    }
    BitAnd | BitOr | BitXor => {
      guard a == b && a is (Bit(_) | UInt(Some(_)) | Angle(Some(_))) else {
        raise op.span.build_error(
          "bitwise operands must have matching types and widths",
        )
      }
      a
    }
    ShiftLeft | ShiftRight => {
      guard a is (Bit(_) | UInt(Some(_)) | Angle(Some(_))) &&
        b is (Int(_) | UInt(_)) else {
        raise op.span.build_error(
          "expected a bit sequence and an integer shift count",
        )
      }
      a
    }
    _ => {
      guard arithmetic_type(op.value, a, b) is Some(result) else {
        raise op.span.build_error("incompatible operands for arithmetic")
      }
      result
    }
  }
}

///|
/// A compound assignment applies the operator first. Its result must fit
/// the destination under the same conversion rules as a plain assignment.
fn check_assignment(
  op : Spanned[AssignOp],
  target : @semantic.Type,
  source : @semantic.Type,
) -> Unit raise @builder.BuildError {
  let binary : BinaryOp? = match op.value {
    Assign | BitNot => None
    Add => Some(Add)
    Sub => Some(Sub)
    Mul => Some(Mul)
    Div => Some(Div)
    Mod => Some(Mod)
    Pow => Some(Pow)
    BitAnd => Some(BitAnd)
    BitOr => Some(BitOr)
    BitXor => Some(BitXor)
    ShiftLeft => Some(ShiftLeft)
    ShiftRight => Some(ShiftRight)
  }
  let result = if binary is Some(value) {
    binary_type({ value, span: op.span, }, target, source)
  } else if op.value is BitNot {
    unary_type({ value: BitNot, span: op.span, }, source)
  } else {
    source
  }
  guard result.can_assign_to(target) else {
    raise op.span.build_error("incompatible assignment types")
  }
}

///|
fn index_type(
  base : @semantic.Type,
  index : @semantic.Type,
  span : Span,
) -> @semantic.Type raise @builder.BuildError {
  guard index is (Int(_) | UInt(_)) else {
    raise span.build_error("expected an integer index")
  }
  match base {
    Bit(Some(_)) | Int(Some(_)) | UInt(Some(_)) | Angle(Some(_)) => Bit(None)
    Qubit(Some(_)) => Qubit(None)
    ArrayType(element, sizes) if sizes.length() == 1 => element
    ArrayType(element, sizes) if sizes.length() > 1 =>
      ArrayType(element, ReadOnlyArray::from_array(sizes[1:]))
    _ => raise span.build_error("cannot index this type")
  }
}

///|
fn call_type(
  name : StringView,
  args : Array[@semantic.Type],
  span : Span,
) -> @semantic.Type raise @builder.BuildError {
  match (name, args) {
    ("rotl" | "rotr", [Bit(_) | UInt(Some(_)) as value, Int(_) | UInt(_)]) =>
      value
    ("popcount", [Bit(_)]) => UInt(None)
    ("sin" | "cos" | "tan", [Angle(_)]) => Float(None)
    ("pow" | "mod", [a, b]) => {
      guard numeric_type(a, b) is Some(result) else {
        raise span.build_error("expected numeric arguments")
      }
      result
    }
    (_, [Int(_) | UInt(_) | Float(_)]) if @builder.math_function(name)
      is Some(_) => Float(None)
    _ => raise span.build_error("invalid arguments for '\{name}'")
  }
}

///|
fn concat_type(
  a : @semantic.Type,
  b : @semantic.Type,
  span : Span,
) -> @semantic.Type raise @builder.BuildError {
  fn total(x : Int32?, y : Int32?) -> Int32? raise @builder.BuildError {
    let l = x.unwrap_or(1)
    let r = y.unwrap_or(1)
    guard l <= 2147483647 - r else {
      raise span.build_error("concatenation is too large")
    }
    Some(l + r)
  }
  match (a, b) {
    (Bit(x), Bit(y)) => Bit(total(x, y))
    (Qubit(x), Qubit(y)) => Qubit(total(x, y))
    _ => raise span.build_error("cannot concatenate qubits and classical bits")
  }
}
