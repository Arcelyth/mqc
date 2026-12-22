///|
fn resolve_type(
  ty : Spanned[Type],
  integer : (Spanned[Expr]) -> Int32 raise @builder.BuildError,
) -> @semantic.Type raise @builder.BuildError {
  fn size(expr : Spanned[Expr]) -> Int32 raise @builder.BuildError {
    let n = integer(expr)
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
    resolve_type(base, integer)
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
