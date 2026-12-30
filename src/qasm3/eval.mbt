///|
using @semantic {type EvalValue}

///|
#inline
fn arithmetic_op(
  op : Spanned[BinaryOp],
) -> @builder.ArithmeticOp raise @builder.BuildError {
  match op.value {
    Add => Add
    Sub => Sub
    Mul => Mul
    Div => Div
    Mod => Mod
    Pow => Pow
    _ => raise op.span.build_error("unsupported arithmetic operator")
  }
}

///|
fn eval_constant(
  symbols : SymbolTable,
  init : Spanned[Initializer],
) -> EvalValue raise @builder.BuildError {
  guard init.value is Value({ value: Expression(expr), .. }) else {
    raise init.span.build_error("expected a constant initializer")
  }
  let value = eval_const_expr(symbols, expr)
  guard !(value is Symbolic(_, _)) else {
    raise expr.span.build_error("expected a constant value")
  }
  value
}

///|
fn eval_name(
  symbols : SymbolTable,
  name : StringView,
  span : Span,
  constant : Bool,
) -> EvalValue raise @builder.BuildError {
  if @builder.math_constant(name) is Some(n) {
    return Real(n, None)
  }
  match symbols.resolve(name.to_owned()) {
    Some(Const(value)) | Some(Input(value)) => value
    Some(Local(_, cell)) => {
      guard !constant else {
        raise span.build_error("variable '\{name}' is not a constant")
      }
      guard cell.val is Some(value) else {
        raise span.build_error("read of uninitialized variable '\{name}'")
      }
      value
    }
    Some(Formal(Angle(i))) =>
      Symbolic(Parameter(i, span.source_range()), Float(None))
    Some(Formal(Qubit(_))) =>
      raise span.build_error("qubit used as a numeric parameter")
    Some(Decl(Duration(t))) if !constant => Duration(t)
    Some(Index(_, _)) if constant =>
      raise span.build_error("loop variable '\{name}' is not a constant")
    Some(Index(value, on_read)) => {
      on_read()
      value
    }
    _ => raise span.build_error("unknown numeric parameter '\{name}'")
  }
}

///|
fn integer_literal(
  text : StringView,
  span : Span,
) -> EvalValue raise @builder.BuildError {
  let digits = text.replace_all(old="_", new="")
  let (value, radix) = match digits[:] {
    ['0', 'b' | 'B', .. rest] => (rest, 2)
    ['0', 'x' | 'X', .. rest] => (rest, 16)
    ['0', 'o', .. rest] => (rest, 8)
    _ => (digits[:], 10)
  }
  let n = @string.parse_bigint(value, radix~) catch {
    _ => raise span.build_error("invalid integer literal")
  }
  guard n.bit_length() <= @semantic.MaxIntegerBits else {
    raise span.build_error("integer literal is too large")
  }
  Integer(n, Int(None))
}

///|
fn float_literal(
  text : StringView,
  span : Span,
) -> Double raise @builder.BuildError {
  let n = @string.parse_double(text.replace_all(old="_", new="")) catch {
    _ => raise span.build_error("invalid float literal")
  }
  guard n.is_finite() else {
    raise span.build_error("float literal must be finite")
  }
  n
}

///|
fn eval_literal(
  literal : Literal,
  span : Span,
) -> EvalValue raise @builder.BuildError {
  match literal {
    Boolean(b) => Boolean(b)
    Timing(text) =>
      Duration(@builder.duration_literal(text, span.source_range()))
    Integer(text) => integer_literal(text, span)
    Float(text) => Real(float_literal(text, span), None)
    Bits(text) => {
      let digits = text[1:text.length() - 1].replace_all(old="_", new="")
      let bits = @string.parse_bigint(digits, radix=2) catch {
        _ => raise span.build_error("invalid bit string")
      }
      Bits(bits, Some(digits.length()))
    }
    Imaginary(text) => {
      let im = float_literal(text[:text.length() - 2].trim(), span)
      Complex(@maths.Complex::new(0.0, im), None)
    }
  }
}

///|
fn eval_const_integer(
  symbols : SymbolTable,
  expr : Spanned[Expr],
) -> Int32 raise @builder.BuildError {
  eval_const_expr(symbols, expr).integer(expr.span.source_range())
}

///|
fn eval_const_expr(
  symbols : SymbolTable,
  expr : Spanned[Expr],
  depth~ : Int32 = 0,
) -> EvalValue raise @builder.BuildError {
  guard depth < 256 else {
    raise expr.span.build_error("expression is too deeply nested")
  }
  fn eval(e : Spanned[Expr]) -> EvalValue raise @builder.BuildError {
    eval_const_expr(symbols, e, depth=depth + 1)
  }
  match expr.value {
    Identifier(name) => eval_name(symbols, name, expr.span, true)
    Group(inner) => eval(inner)
    Cast(ty, arg) =>
      eval(arg).convert(
        resolve_type(ty, symbols),
        expr.span.source_range(),
        explicit=true,
      )
    Unary(op, arg) => eval_unary(eval(arg), op)
    Binary(op, left, right) => {
      let lhs = eval(left)
      if short_circuit(symbols, lhs, op, right) is Some(result) {
        return result
      }
      eval_binary(lhs, op, eval(right))
    }
    Call({ value: "sizeof", .. }, args) => {
      guard args.value.length() is (1 | 2) &&
        expr_type(symbols, args.value[0], depth=depth + 1)
        is ArrayRef(_, Sizes(shape), ..) else {
        raise expr.span.build_error("expected an array with fixed dimensions")
      }
      let axis = if args.value.length() == 1 {
        0
      } else {
        eval(args.value[1]).integer(args.value[1].span.source_range())
      }
      array_size(shape, axis, expr.span)
    }
    Call(name, args) => {
      if symbols.resolve(name.value.to_owned()) is Some(Routine(_, _, _, _)) {
        raise name.span.build_error("subroutine call is not allowed here")
      }
      @semantic.eval_builtin(
        name.value,
        args.value.map(eval),
        expr.span.source_range(),
      )
    }
    Index(base, { value: Items([Single(i)]), .. }) =>
      eval(base).index(eval(i), base.span.source_range(), i.span.source_range())
    Index(base, idx) => eval_bit_slice(eval(base), idx, eval)
    Literal(literal) => eval_literal(literal, expr.span)
    _ => raise expr.span.build_error("unsupported constant expression")
  }
}

///|
/// Check if short-circuit eval is valid.
fn short_circuit(
  symbols : SymbolTable,
  lhs : EvalValue,
  op : Spanned[BinaryOp],
  right : Spanned[Expr],
) -> EvalValue? raise @builder.BuildError {
  guard op.value is (LogicalAnd | LogicalOr) else { return None }
  let value = lhs.truth(op.span.source_range())
  if value == (op.value is LogicalAnd) {
    return None
  }
  ignore(binary_type(op, lhs.ty(), expr_type(symbols, right)))
  Some(Boolean(value))
}

///|
fn eval_unary(
  value : EvalValue,
  op : Spanned[UnaryOp],
) -> EvalValue raise @builder.BuildError {
  let span = op.span.source_range()
  ignore(unary_type(op, value.ty()))
  match op.value {
    LogicalNot => Boolean(!value.truth(span))
    BitNot => {
      let (bits, w) = value.bit_pattern(span)
      value.with_bits(bits ^ ((1N << w) - 1N), w, span)
    }
    Neg => value.negative(span)
  }
}

///|
/// Keep the left operand's width. Bits shifted past either end are discarded.
fn eval_bitwise(
  lhs : EvalValue,
  op : BinaryOp,
  rhs : EvalValue,
  span : @builder.SourceRange,
) -> EvalValue raise @builder.BuildError {
  let (a, w) = lhs.bit_pattern(span)
  let value = match op {
    ShiftLeft | ShiftRight => {
      guard rhs is Integer(count, _) && count >= 0N else {
        raise Invalid(span, "negative shift count")
      }
      if count.compare_int(w) >= 0 {
        0N
      } else if op is ShiftRight {
        a >> count.to_int()
      } else {
        (a << count.to_int()) & ((1N << w) - 1N)
      }
    }
    _ => {
      let (b, _) = rhs.bit_pattern(span)
      match op {
        BitAnd => a & b
        BitOr => a | b
        BitXor => a ^ b
        _ => raise Invalid(span, "expected a bitwise operator")
      }
    }
  }
  lhs.with_bits(value, w, span)
}

///|
fn eval_binary(
  lhs : EvalValue,
  op : Spanned[BinaryOp],
  rhs : EvalValue,
) -> EvalValue raise @builder.BuildError {
  let span = op.span.source_range()
  if op.value is (Add | Sub | Mul | Div | Mod | Pow) {
    return lhs.arithmetic(arithmetic_op(op), rhs, span)
  }
  ignore(binary_type(op, lhs.ty(), rhs.ty()))
  match op.value {
    LogicalAnd => Boolean(lhs.truth(span) && rhs.truth(span))
    LogicalOr => Boolean(lhs.truth(span) || rhs.truth(span))
    BitAnd | BitOr | BitXor | ShiftLeft | ShiftRight =>
      eval_bitwise(lhs, op.value, rhs, span)
    _ => {
      let order = lhs.compare_values(rhs, span)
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
  }
}

///|
fn array_size(
  shape : ReadOnlyArray[Int32],
  axis : Int32,
  span : Span,
) -> EvalValue raise BuildError {
  guard axis >= 0 && axis < shape.length() else {
    raise span.build_error("sizeof dimension out of bounds")
  }
  Integer(@bigint.BigInt::from_int(shape[axis]), UInt(None))
}

///|
fn assigned_value(
  current : EvalValue?,
  op : Spanned[AssignOp],
  rhs : EvalValue,
) -> EvalValue raise BuildError {
  if assignment_binary(op.value) is Some(binary) {
    guard current is Some(lhs) else {
      raise op.span.build_error(
        "compound assignment to an uninitialized variable",
      )
    }
    eval_binary(lhs, { value: binary, span: op.span, }, rhs)
  } else if op.value is BitNot {
    eval_unary(rhs, { value: BitNot, span: op.span, })
  } else {
    rhs
  }
}

///|
fn indexed_name(expr : Spanned[Expr]) -> LValue raise BuildError {
  let indices = []
  let mut base = expr
  for ;; {
    match base.value {
      Group(inner) => base = inner
      Index(inner, idx) => {
        indices.push(idx)
        base = inner
      }
      Identifier(value) =>
        return { name: { value, span: base.span, }, indices: indices.rev(), }
      _ => raise base.span.build_error("expected a declared name")
    }
  }
}

///|
type Eval = (Spanned[Expr]) -> EvalValue raise BuildError

///|
fn eval_sizeof(
  symbols : SymbolTable,
  args : Array[Spanned[Expr]],
  span : Span,
  eval : Eval,
) -> EvalValue raise BuildError {
  guard args.length() is (1 | 2) else {
    raise span.build_error("sizeof expects an array and an optional dimension")
  }
  let view = eval_array(symbols, args[0], eval)
  let axis = if args.length() == 1 {
    0
  } else {
    eval(args[1]).integer(args[1].span.source_range())
  }
  array_size(view.shape, axis, span)
}

///|
fn initialize_array(
  symbols : SymbolTable,
  dest : @semantic.ArrayRef,
  init : Spanned[Initializer],
  eval : Eval,
) -> Unit raise BuildError {
  let span = init.span.source_range()
  match init.value {
    ArrayLiteral(items) => {
      guard !dest.shape.is_empty() && items.length() == dest.shape[0] else {
        raise init.span.build_error(
          "array initializer does not match its dimensions",
        )
      }
      for i, item in items {
        initialize_array(
          symbols,
          dest.select([Single(i, span)], span),
          item,
          eval,
        )
      }
    }
    Value({ value: Expression(expr), .. }) =>
      if dest.shape.is_empty() {
        dest.write(eval(expr), span)
      } else {
        dest.copy_from(eval_array(symbols, expr, eval), span)
      }
    _ => raise init.span.build_error("expected a classical initializer")
  }
}

///|
fn assign_array(
  symbols : SymbolTable,
  dest : @semantic.ArrayRef,
  op : Spanned[AssignOp],
  expr : Spanned[Expr],
  eval : Eval,
) -> Unit raise BuildError {
  let span = op.span.source_range()
  if dest.shape.is_empty() {
    let rhs = eval(expr)
    check_assignment(op, dest.element, rhs.ty())
    let current = if op.value is (Assign | BitNot) {
      None
    } else {
      Some(dest.read(span))
    }
    dest.write(assigned_value(current, op, rhs), span)
  } else {
    guard op.value is Assign else {
      raise op.span.build_error("expected a scalar destination")
    }
    dest.copy_from(eval_array(symbols, expr, eval), span)
  }
  symbols.array_writes += 1
}

///|
fn eval_array(
  symbols : SymbolTable,
  expr : Spanned[Expr],
  eval : Eval,
  target? : @semantic.Type,
) -> @semantic.ArrayRef raise BuildError {
  let ref_ = indexed_name(expr)
  guard symbols.resolve(ref_.name.value.to_owned())
    is Some(ArrayData(ArrayRef(_, _, mutable~), array, _)) else {
    raise expr.span.build_error("expected an array argument")
  }
  let view = subscript(array, ref_.indices, eval)
  if target is Some(param) {
    guard !view.shape.is_empty() else {
      raise expr.span.build_error("expected an array argument")
    }
    @semantic.check_array_argument(
      ArrayRef(view.element, Sizes(view.shape), mutable~),
      param,
      expr.span.source_range(),
    )
  }
  view
}

///|
fn eval_bit_slice(
  value : EvalValue,
  idx : Spanned[IndexList],
  eval : Eval,
) -> EvalValue raise BuildError {
  let span = idx.span.source_range()
  let (bits, width) = value.bit_pattern(span)
  let positions = bit_positions(idx, width, eval)
  let mut result = 0N
  for i, position in positions {
    if ((bits >> position) & 1N) != 0N {
      result = result | (1N << i)
    }
  }
  Bits(result, Some(positions.length()))
}

///|
fn bit_positions(
  idx : Spanned[IndexList],
  width : Int32,
  eval : Eval,
) -> Array[Int32] raise BuildError {
  match eval_indices(idx, eval) {
    [Set(items)] => @semantic.index_set(items, width, idx.span.source_range())
    [Range(start, step, stop, span)] => {
      let (first, count) = @semantic.slice_range(start, step, stop, width, span)
      Array::makei(count, i => first + i * step)
    }
    _ => raise idx.span.build_error("expected one bit range or index set")
  }
}

///|
fn eval_indices(
  index : Spanned[IndexList],
  eval : Eval,
) -> Array[@semantic.Subscript] raise BuildError {
  fn integer(
    e : Spanned[Expr],
  ) -> (Int32, @builder.SourceRange) raise BuildError {
    let span = e.span.source_range()
    (eval(e).integer(span), span)
  }
  match index.value {
    Set(values) => [Set(values.map(integer))]
    Items(items) =>
      items.map(item => {
        match item {
          Single(e) => {
            let (i, span) = integer(e)
            Single(i, span)
          }
          Range(bounds) => {
            let step = bounds.value.step.map(e => integer(e).0).unwrap_or(1)
            Range(
              bounds.value.start.map(integer),
              step,
              bounds.value.stop.map(integer),
              bounds.span.source_range(),
            )
          }
        }
      })
  }
}

///|
fn subscript(
  array : @semantic.ArrayRef,
  indices : Array[Spanned[IndexList]],
  eval : Eval,
) -> @semantic.ArrayRef raise BuildError {
  indices.fold(init=array, (view, index) => {
    view.select(eval_indices(index, eval)[:], index.span.source_range())
  })
}

///|
fn selected_case(
  symbols : SymbolTable,
  target : Int32,
  arms : Array[Spanned[SwitchArm]],
  span : Span,
) -> Spanned[Stmt]? raise BuildError {
  let (cases, fallback) = switch_cases(symbols, arms, span, body => body)
  match cases.get(target) {
    Some(body) => Some(body)
    None => fallback
  }
}
