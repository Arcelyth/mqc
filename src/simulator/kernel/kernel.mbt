///|
/// A local numerical operation used by the simulator.
enum Kernel {
  Dense(ArrayView[@maths.Complex], Int32)
  Monomial(ReadOnlyArray[Int32], ReadOnlyArray[@maths.Complex])
  Controlled(Kernel, Int32, Int32)
  Scaled(Kernel, Double)
  Kraus(Int32, Array[Kernel])
}

///|
priv struct KernelArgs {
  input_re : ArrayView[Double]
  input_im : ArrayView[Double]
  output_re : MutArrayView[Double]
  output_im : MutArrayView[Double]
}

///|
pub fn Kernel::dense(matrix : @maths.CMat) -> Kernel {
  Dense(matrix.coefficients(), matrix.rows())
}

///|
pub fn Kernel::from_gate(gate : @gate.Gate) -> Kernel raise @gate.GateError {
  match gate {
    Standard(gate) => {
      let matrix = standard_matrix(gate)
      match @gate.monomial_entries(matrix) {
        Some((columns, phases)) => Monomial(columns, phases)
        None => Kernel::dense(matrix)
      }
    }
    Dense(matrix~, ..) => Kernel::dense(matrix)
    Monomial(columns~, phases~, ..) => Monomial(columns, phases)
    Controlled(shape~, target~, offset~, ..) =>
      Controlled(Kernel::from_gate(target), shape.size(), offset)
  }
}

///|
/// The standard matrices put the first operand in the least significant bit.
/// Local simulator blocks use the first operand as the most significant digit.
fn standard_matrix(
  gate : @gate.StandardGate,
) -> @maths.CMat raise @gate.GateError {
  let matrix = gate.matrix()
  let size = matrix.rows()
  if size == 2 {
    return matrix
  }
  let rank = size.ctz()
  let basis = Array::makei(size, index => {
    let mut reversed = 0
    for bit in 0..<rank {
      reversed = (reversed << 1) | ((index >> bit) & 1)
    }
    reversed
  })
  let ordered = try! @maths.Matrix::generate(size, size, (row, col) => {
    matrix.at(basis[row], basis[col])
  })
  ordered
}

///|
pub fn Kernel::from_channel(channel : @qinfo.Channel) -> Kernel {
  let operators = match channel.mixture_terms() {
    Some(terms) =>
      terms
      .iter()
      .map(term => Scaled(Kernel::dense(term.1), term.0.sqrt()))
      .collect()
    None => channel.kraus_operators().map(Kernel::dense).collect()
  }
  Kraus(channel.size(), operators)
}

///|
fn Kernel::size(self : Kernel) -> Int32 {
  match self {
    Dense(_, size) | Controlled(_, size, _) => size
    Monomial(columns, _) => columns.length()
    Scaled(inner, _) => inner.size()
    Kraus(size, _) => size * size
  }
}

///|
fn Kernel::apply(self : Kernel, args : KernelArgs) -> Unit {
  match self {
    Dense(data, size) => apply_dense(data, size, args)
    Monomial(columns, phases) => apply_monomial(columns, phases, args)
    Controlled(inner, size, offset) =>
      apply_controlled(inner, size, offset, args)
    Scaled(inner, scale) => {
      inner.apply(args)
      for i in 0..<inner.size() {
        args.output_re[i] *= scale
        args.output_im[i] *= scale
      }
    }
    Kraus(size, operators) => apply_kraus(size, operators, args)
  }
}

///|
fn apply_dense(
  data : ArrayView[@maths.Complex],
  size : Int32,
  args : KernelArgs,
) -> Unit {
  for row in 0..<size {
    let mut re = 0.0
    let mut im = 0.0
    for col in 0..<size {
      let value = data[row * size + col]
      re += value.re * args.input_re[col] - value.im * args.input_im[col]
      im += value.re * args.input_im[col] + value.im * args.input_re[col]
    }
    args.output_re[row] = re
    args.output_im[row] = im
  }
}

///|
fn apply_monomial(
  columns : ReadOnlyArray[Int32],
  phases : ReadOnlyArray[@maths.Complex],
  args : KernelArgs,
) -> Unit {
  for row, col in columns {
    let value = phases[row]
    args.output_re[row] = value.re * args.input_re[col] -
      value.im * args.input_im[col]
    args.output_im[row] = value.re * args.input_im[col] +
      value.im * args.input_re[col]
  }
}

///|
fn apply_controlled(
  inner : Kernel,
  size : Int32,
  offset : Int32,
  args : KernelArgs,
) -> Unit {
  for i in 0..<size {
    args.output_re[i] = args.input_re[i]
    args.output_im[i] = args.input_im[i]
  }
  let end = offset + inner.size()
  inner.apply({
    input_re: args.input_re[offset:end],
    input_im: args.input_im[offset:end],
    output_re: args.output_re.mut_view(start=offset, end~),
    output_im: args.output_im.mut_view(start=offset, end~),
  })
}
