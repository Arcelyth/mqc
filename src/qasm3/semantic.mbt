///|
fn resolve_type(
  ty : Spanned[Type],
  symbols : SymbolTable,
) -> @semantic.Type raise @builder.BuildError {
  fn size(expr : Spanned[Expr]) -> Int32 raise @builder.BuildError {
    let n = eval_const_integer(symbols, expr)
    guard n > 0 else {
      raise expr.span.build_error("type width or dimension must be positive")
    }
    n
  }

  fn precision(expr : Spanned[Expr]) -> Int32 raise @builder.BuildError {
    let n = size(expr)
    guard n is (32 | 64) else {
      raise expr.span.build_error("unsupported floating-point precision")
    }
    n
  }

  fn width(expr : Spanned[Expr]) -> Int32 raise @builder.BuildError {
    let n = size(expr)
    guard n <= @semantic.MaxIntegerBits else {
      raise expr.span.build_error(
        "integer width exceeds \{@semantic.MaxIntegerBits} bits",
      )
    }
    n
  }

  fn dimensions(
    sizes : Array[Spanned[Expr]],
  ) -> ReadOnlyArray[Int32] raise @builder.BuildError {
    guard !sizes.is_empty() else {
      raise ty.span.build_error("expected at least one array dimension")
    }
    guard sizes.length() <= 7 else {
      raise ty.span.build_error("array rank exceeds seven")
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
    Int(w) => Int(w.map(width))
    UInt(w) => UInt(w.map(width))
    Float(w) => Float(w.map(precision))
    Angle(w) => {
      let bits = w.map(size)
      if bits is Some(n) && n > 64 {
        raise ty.span.build_error("angle width exceeds 64 bits")
      }
      Angle(bits)
    }
    Complex(None) => Complex(None)
    Complex(Some(base)) => {
      guard base.value is Float(w) else {
        raise base.span.build_error("complex components must be floats")
      }
      Complex(w.map(precision))
    }
    Bool => Bool
    Duration => Duration
    Stretch => Stretch
    ArrayType(base, sizes) => {
      let elem = element(base)
      ArrayType(elem, dimensions(sizes))
    }
    ArrayReference(access, base, dims) => {
      let elem = element(base)
      let shape : @semantic.Shape = match dims {
        Sizes(sizes) => Sizes(dimensions(sizes))
        Rank(rank) => {
          let n = size(rank)
          guard n <= 7 else {
            raise rank.span.build_error("array rank exceeds seven")
          }
          Rank(n)
        }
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
        Some(ArrayData(ty, _, _)) => ty
        Some(Index(value, _)) => value.ty()
        Some(Typed(ty)) | Some(Local(ty, _)) => ty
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
    Index(base, idx) => indexed_type(symbols, infer(base), idx, depth + 1)
    Call(name, args) => {
      let types = args.value.map(infer)
      guard symbols.resolve(name.value.to_owned())
        is Some(Routine(_, params, result, _)) else {
        return @semantic.call_type(name.value, types, expr.span.source_range())
      }
      guard types.length() == params.length() else {
        raise name.span.build_error(
          "expected \{params.length()} arguments for '\{name.value}'",
        )
      }
      for i, ty in types {
        if params[i] is ArrayRef(_, _, ..) {
          @semantic.check_array_argument(
            ty,
            params[i],
            args.value[i].span.source_range(),
          )
          continue
        }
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
      guard @semantic.comparable(a, b, equality=op.value is (Equal | NotEqual)) else {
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
      guard @semantic.arithmetic_type(arithmetic_op(op), a, b) is Some(result) else {
        raise op.span.build_error("incompatible operands for arithmetic")
      }
      result
    }
  }
}

///|
fn assignment_binary(op : AssignOp) -> BinaryOp? {
  match op {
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
}

///|
/// A compound assignment applies the operator first. Its result must fit
/// the destination under the same conversion rules as a plain assignment.
fn check_assignment(
  op : Spanned[AssignOp],
  target : @semantic.Type,
  source : @semantic.Type,
) -> Unit raise @builder.BuildError {
  let result = if assignment_binary(op.value) is Some(value) {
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
fn loop_type(
  ty : Spanned[Type],
  domain : Iteration,
  symbols : SymbolTable,
) -> @semantic.Type raise BuildError {
  let index = resolve_type(ty, symbols)
  if domain is Expression(expr) {
    if symbols.base_symbol(expr) is Some(Decl(Wires(_) | Alias(_))) {
      guard index is Bit(None) else {
        raise ty.span.build_error("expected a bit loop variable")
      }
      return index
    }
    guard expr_type(symbols, expr) is ArrayRef(element, shape, ..) &&
      (shape is Rank(1) || (shape is Sizes(sizes) && sizes.length() == 1)) else {
      raise expr.span.build_error("expected a one-dimensional array")
    }
    guard !(index is Complex(_)) && element.can_promote_to(index) else {
      raise ty.span.build_error(
        "array element cannot be promoted to the loop variable type",
      )
    }
  } else if domain is Set(items) {
    for item in items {
      let source = expr_type(symbols, item)
      // Unsized numbers take the loop variable's width when converted.
      let compatible = match (source, index) {
        (Int(None) | UInt(None), Int(_) | UInt(_)) | (Float(None), Float(_)) =>
          true
        (_, Complex(_) | Stretch) => false
        _ => source.can_promote_to(index)
      }
      guard compatible else {
        raise item.span.build_error(
          "set element cannot be promoted to the loop variable type",
        )
      }
    }
  } else if !(index is (Int(_) | UInt(_))) {
    raise ty.span.build_error("expected int or uint loop variable")
  }
  index
}

///|
fn needs_interpreter(stmt : Spanned[Stmt]) -> Bool {
  match stmt.value {
    Return(_)
    | Break
    | Continue
    | ClassicalDecl(_, _, _)
    | Assignment(_, _, _) => true
    Scope(stmts) => stmts.iter().any(needs_interpreter)
    If(_, yes, no) =>
      needs_interpreter(yes) || (no is Some(other) && needs_interpreter(other))
    For(_, _, _, body) | While(_, body) => needs_interpreter(body)
    Switch(_, arms) =>
      arms
      .iter()
      .any(arm => {
        match arm.value {
          Case(_, body) | Default(body) =>
            body.value.iter().any(needs_interpreter)
        }
      })
    _ => false
  }
}

///|
fn check_returns(
  symbols : SymbolTable,
  def : Subroutine,
  params : Array[@semantic.Type],
  result : @semantic.Type,
) -> Unit raise BuildError {
  symbols.enter(Definition)
  defer symbols.leave()
  for i, p in def.parameters {
    let ty = params[i]
    symbols.bind(
      p.value.name,
      if ty is (Qubit(_) | ArrayRef(_, _, ..)) {
        Typed(ty)
      } else {
        Local(ty, Ref(None))
      },
    )
  }
  let paths = check_sequence(symbols, def.body.value, result)
  if !(result is Void) && !(paths is Returns) {
    raise def.name.span.build_error("missing subroutine return value")
  }
}

///|
/// A break or continue can bypass a later return in the same loop.
priv enum Paths {
  FallsThrough
  Returns
  MayJump
}

///|
fn Paths::merge(self : Paths, other : Paths) -> Paths {
  match (self, other) {
    (MayJump, _) | (_, MayJump) => MayJump
    (Returns, Returns) => Returns
    _ => FallsThrough
  }
}

///|
fn check_sequence(
  symbols : SymbolTable,
  stmts : Array[Spanned[Stmt]],
  result : @semantic.Type,
) -> Paths raise BuildError {
  let mut jumps = false
  for stmt in stmts {
    match check_statement(symbols, stmt, result) {
      Returns => return if jumps { MayJump } else { Returns }
      MayJump => jumps = true
      FallsThrough => ()
    }
  }
  if jumps {
    MayJump
  } else {
    FallsThrough
  }
}

///|
fn check_block(
  symbols : SymbolTable,
  body : Spanned[Stmt],
  result : @semantic.Type,
) -> Paths raise BuildError {
  if body.value is Scope(_) {
    return check_statement(symbols, body, result)
  }
  symbols.enter(Block)
  defer symbols.leave()
  check_statement(symbols, body, result)
}

///|
fn check_statement(
  symbols : SymbolTable,
  stmt : Spanned[Stmt],
  result : @semantic.Type,
) -> Paths raise BuildError {
  match stmt.value {
    Return(None) => {
      guard result is Void else {
        raise stmt.span.build_error("expected a return value")
      }
      Returns
    }
    Return(Some(value)) => {
      guard !(result is Void) else {
        raise stmt.span.build_error("a void subroutine cannot return a value")
      }
      check_return_type(symbols, value, result)
      Returns
    }
    Scope(stmts) => {
      symbols.enter(Block)
      defer symbols.leave()
      check_sequence(symbols, stmts, result)
    }
    If(cond, yes, no) => {
      let left = check_block(symbols, yes, result)
      let right = if no is Some(other) {
        check_block(symbols, other, result)
      } else {
        Paths::FallsThrough
      }
      match known_condition(symbols, cond) {
        Some(true) => left
        Some(false) => right
        _ => left.merge(right)
      }
    }
    While(cond, body) => {
      let taken = known_condition(symbols, cond)
      symbols.enter(Loop)
      defer symbols.leave()
      let paths = check_statement(symbols, body, result)
      if taken is Some(true) && paths is Returns {
        Returns
      } else {
        FallsThrough
      }
    }
    For(ty, name, domain, body) => {
      let nonempty = nonempty_domain(symbols, domain.value)
      let index = loop_type(ty, domain.value, symbols)
      symbols.enter(Loop)
      defer symbols.leave()
      symbols.bind(
        name,
        if domain.value is Expression(_) {
          Local(index, Ref(None))
        } else {
          Typed(index)
        },
      )
      let paths = check_statement(symbols, body, result)
      if paths is Returns && nonempty {
        Returns
      } else {
        FallsThrough
      }
    }
    Switch(cond, arms) => check_switch_returns(symbols, cond, arms, result)
    Break | Continue => {
      guard symbols.scope.in_loop() else {
        raise stmt.span.build_error("loop jump outside a loop")
      }
      MayJump
    }
    _ => {
      check_local_statement(symbols, stmt)
      FallsThrough
    }
  }
}

///|
fn check_local_statement(
  symbols : SymbolTable,
  stmt : Spanned[Stmt],
) -> Unit raise BuildError {
  match stmt.value {
    Constant(ty, name, init) => {
      let target = resolve_type(ty, symbols)
      let value = eval_constant(symbols, init)
      let symbol : Symbol = Const(
        value.convert(target, init.span.source_range()),
      )
      symbols.bind(name, symbol)
    }
    Alias(name, parts) => {
      let mut ty = None
      for part in parts {
        let current = expr_type(symbols, part) catch { _ => return }
        ty = Some(
          if ty is Some(prev) {
            @semantic.concat_type(prev, current, part.span.source_range())
          } else {
            current
          },
        )
      }
      if ty is Some(t) {
        symbols.bind(name, Typed(t))
      }
    }
    ClassicalDecl(ty, name, init) => {
      let target = resolve_type(ty, symbols)
      guard !(ty.value is ArrayType(_, _)) &&
        target
        is (Bool
        | Bit(_)
        | Int(_)
        | UInt(_)
        | Float(_)
        | Complex(_)
        | Angle(_)
        | Duration) else {
        raise ty.span.build_error("expected a supported scalar type")
      }
      if init is Some(i) {
        let expr = local_initializer(i)
        guard expr_type(symbols, expr).can_assign_to(target) else {
          raise i.span.build_error("incompatible initializer type")
        }
      }
      symbols.bind(name, Local(target, Ref(None)))
    }
    Expression({ value: Call(name, args), .. }) =>
      if symbols.resolve(name.value.to_owned())
        is Some(Routine(_, params, _, _)) {
        for i, param in params {
          if param is ArrayRef(_, _, ..) && i < args.value.length() {
            @semantic.check_array_argument(
              expr_type(symbols, args.value[i]),
              param,
              args.value[i].span.source_range(),
            )
          }
        }
      }
    Assignment(dest, op, value) => {
      let mut target = match symbols.resolve(dest.value.name.value.to_owned()) {
        Some(Typed(ArrayRef(_, _, mutable=false))) =>
          raise dest.span.build_error("cannot assign to a readonly array")
        Some(Typed(ArrayRef(_, _, ..) as ty)) => ty
        _ => symbols.resolve_local(dest.value.name).0
      }
      for idx in dest.value.indices {
        target = indexed_type(symbols, target, idx, 0)
      }
      guard value.value is Expression(expr) else {
        raise value.span.build_error(
          "cannot store a measurement in a local variable",
        )
      }
      let source = expr_type(symbols, expr)
      if target is ArrayRef(elem, shape, ..) && op.value is Assign {
        guard source.can_borrow_as(ArrayRef(elem, shape, mutable=false)) else {
          raise op.span.build_error("incompatible array assignment")
        }
      } else {
        check_assignment(op, target, source)
      }
    }
    _ => ()
  }
}

///|
/// A condition that reads a parameter is unknown until the call.
fn known_condition(symbols : SymbolTable, cond : Spanned[Expr]) -> Bool? {
  Some(eval_const_expr(symbols, cond).truth(cond.span.source_range())) catch {
    _ => None
  }
}

///|
fn nonempty_domain(symbols : SymbolTable, domain : Iteration) -> Bool {
  match domain {
    // Array sizes are positive and empty slices are rejected.
    Expression(_) => true
    Set(values) => !values.is_empty()
    Range({ value: { start: Some(start), stop: Some(stop), step, }, .. }) => {
      fn integer(expr : Spanned[Expr]) -> Int32 raise BuildError {
        eval_const_integer(symbols, expr)
      }
      try {
        let stride = step.map(integer).unwrap_or(1)
        if stride > 0 {
          integer(start) <= integer(stop)
        } else {
          stride < 0 && integer(start) >= integer(stop)
        }
      } catch {
        _ => false
      }
    }
    _ => false
  }
}

///|
fn[T] switch_cases(
  symbols : SymbolTable,
  arms : Array[Spanned[SwitchArm]],
  span : Span,
  visit : (Spanned[Stmt]) -> T raise BuildError,
) -> (Map[Int32, T], T?) raise BuildError {
  let mut fallback = None
  let cases = Map([])
  for arm in arms {
    guard fallback is None else {
      raise arm.span.build_error("default must appear once and last")
    }
    let body = match arm.value {
      Case(_, body) | Default(body) => body
    }
    let branch = visit({ value: Scope(body.value), span: body.span, })
    match arm.value {
      Case(values, _) =>
        for v in values {
          let n = eval_const_integer(symbols, v)
          guard !cases.contains(n) else {
            raise v.span.build_error("duplicate switch label")
          }
          cases[n] = branch
        }
      Default(_) => fallback = Some(branch)
    }
  }
  guard !cases.is_empty() else {
    raise span.build_error("switch requires a case")
  }
  (cases, fallback)
}

///|
fn check_switch_returns(
  symbols : SymbolTable,
  cond : Spanned[Expr],
  arms : Array[Spanned[SwitchArm]],
  result : @semantic.Type,
) -> Paths raise BuildError {
  let mut paths = Paths::Returns
  let (cases, fallback) = switch_cases(symbols, arms, cond.span, body => {
    let branch = check_statement(symbols, body, result)
    paths = paths.merge(branch)
    branch
  })
  let target = eval_const_integer(symbols, cond) catch {
    _ => return if fallback is None { paths.merge(FallsThrough) } else { paths }
  }
  cases.get(target).unwrap_or(fallback.unwrap_or(FallsThrough))
}

///|
fn check_return_type(
  symbols : SymbolTable,
  value : Spanned[Value],
  result : @semantic.Type,
) -> Unit raise BuildError {
  let ty : @semantic.Type = match value.value {
    Expression(expr) => expr_type(symbols, expr)
    Measure({ value: Hardware(_), .. }) => Bit(None)
    Measure({ value: Register(ref_), .. }) => {
      guard result is Bit(_) else {
        raise value.span.build_error("incompatible subroutine return type")
      }
      match ref_.indices {
        [] => {
          guard symbols.resolve(ref_.name.value.to_owned())
            is Some(Typed(Qubit(width))) else {
            // Aliases are resolved when their qubits are bound.
            return
          }
          Bit(width)
        }
        [{ value: Items([Single(_)]), .. }] => Bit(None)
        [{ value: Set(items), .. }] => Bit(Some(items.length()))
        _ => return
      }
    }
  }
  guard ty.can_assign_to(result) else {
    raise value.span.build_error("incompatible subroutine return type")
  }
}

///|
fn local_initializer(
  init : Spanned[Initializer],
) -> Spanned[Expr] raise BuildError {
  guard init.value is Value({ value: Expression(expr), .. }) else {
    raise init.span.build_error(
      "expected a scalar expression for a local variable",
    )
  }
  expr
}

///|
fn local_index(dest : Spanned[LValue]) -> Spanned[Expr]? raise BuildError {
  match dest.value.indices {
    [] => None
    [{ value: Items([Single(i)]), .. }] => Some(i)
    _ => raise dest.span.build_error("expected a single bit index")
  }
}

///|
fn indexed_type(
  symbols : SymbolTable,
  base : @semantic.Type,
  idx : Spanned[IndexList],
  depth : Int32,
) -> @semantic.Type raise BuildError {
  if base is (Bit(Some(w)) | Int(Some(w)) | UInt(Some(w)) | Angle(Some(w))) &&
    !(idx.value is Items([Single(_)])) {
    let positions = bit_positions(idx, w, e => {
      eval_const_expr(symbols, e, depth~)
    })
    return Bit(Some(positions.length()))
  }
  let mut ty = base
  let mut kept = 0
  match idx.value {
    Set(_) => kept = 1
    Items(items) =>
      for item in items {
        match item {
          Single(i) =>
            ty = @semantic.index_type(
              ty,
              expr_type(symbols, i, depth~),
              i.span.source_range(),
            )
          Range(_) => kept += 1
        }
      }
  }
  if kept == 0 {
    return ty
  }
  guard ty is ArrayRef(elem, shape, mutable~) else {
    raise idx.span.build_error("expected an array slice")
  }
  let rank = match shape {
    Sizes(sizes) => sizes.length()
    Rank(n) => n
  }
  guard kept <= rank else {
    raise idx.span.build_error("too many array indices")
  }
  // Slice lengths can depend on the caller. Check their sizes at the call.
  ArrayRef(elem, Rank(rank), mutable~)
}

///|
fn check_array_overlap(
  values : Array[Symbol],
  args : Array[Spanned[Expr]],
) -> Unit raise BuildError {
  for i, arg in values {
    guard arg is ArrayData(ArrayRef(_, _, mutable=true), view, _) else {
      continue
    }
    for j in 0..<i {
      if values[j] is ArrayData(ArrayRef(_, _, mutable=true), other, _) &&
        view.overlaps(other) {
        raise args[i].span.build_error("overlapping mutable array arguments")
      }
    }
  }
}
