///|
/// Errors from validating a quantum channel.
#derive(@debug.Debug)
pub(all) suberror ChannelError {
  EmptyOperators
  InvalidOperatorDimension(Int32, Int32)
  OperatorShapeMismatch(Int32, Int32, Int32, Int32)
  InputShapeMismatch(Int32, Int32, Int32)
  NonFiniteCoefficient(Int32, Int32, Int32)
  IncompleteKraus(Int32, Int32, Double)
  InvalidTolerance(Double)
  InvalidProbability(Int32, Double)
  ProbabilitySum(Double)
  MixtureWidthMismatch(Int32, Int32, Int32)
  NonFiniteGate(Int32)
}

///|
pub extend ChannelError with @debug.Debug::{to_repr}

///|
/// A completely positive and trace-preserving map on ordered qubits.
/// The first operand occupies the least significant bit of a basis index.
///
/// $$
/// \mathcal E(\rho) = \sum_k K_k \rho K_k^\dagger,
/// \qquad \sum_k K_k^\dagger K_k = I.
/// $$
struct Channel {
  name : String
  shape : @maths.Shape
  repr : ChannelRepr
}

///|
priv enum ChannelRepr {
  Kraus(ReadOnlyArray[@maths.CMat])
  Mixture(ReadOnlyArray[(Double, @maths.CMat)])
}

///|
const DEFAULT_TOLERANCE = 1.0e-10

///|
const MAX_TOLERANCE = 1.0e-6

///|
#inline
fn check_tolerance(tolerance : Double) -> Unit raise ChannelError {
  if !(tolerance >= 0.0 && tolerance <= MAX_TOLERANCE) {
    raise InvalidTolerance(tolerance)
  }
}

///|
#inline
fn check_probability(
  index : Int32,
  probability : Double,
) -> Unit raise ChannelError {
  if !(probability >= 0.0 && probability <= 1.0) {
    raise InvalidProbability(index, probability)
  }
}

///|
/// Construct a channel from square Kraus matrices. The matrix dimension
/// determines the number of qubits.
pub fn Channel::kraus(
  operators : ArrayView[@maths.CMat],
  name~ : String = "Kraus",
  tolerance~ : Double = DEFAULT_TOLERANCE,
) -> Channel raise ChannelError {
  check_tolerance(tolerance)
  guard operators.get(0) is Some(first) else { raise EmptyOperators }
  let shape = qubit_shape(first)
  let size = first.rows()
  for index, operator in operators {
    if operator.rows() != size || operator.cols() != size {
      raise OperatorShapeMismatch(index, size, operator.rows(), operator.cols())
    }
    for offset, coefficient in operator.coefficients() {
      if !coefficient.is_finite() {
        raise NonFiniteCoefficient(index, offset / size, offset % size)
      }
    }
  }
  check_completeness(operators, size, tolerance)
  { name, shape, repr: Kraus(ReadOnlyArray::from_array(operators)), }
}

///|
/// Construct a mixture of unitary matrices with the same dimensions.
/// Each execution chooses one matrix with its stated probability.
pub fn Channel::mixture(
  terms : ArrayView[(Double, @maths.CMat)],
  name~ : String = "Mixture",
  tolerance~ : Double = DEFAULT_TOLERANCE,
) -> Channel raise ChannelError {
  check_tolerance(tolerance)
  guard terms.get(0) is Some((_, first)) else { raise EmptyOperators }
  let shape = qubit_shape(first)
  let size = first.rows()
  let mut total = 0.0
  let mut correction = 0.0
  for index, term in terms {
    let (probability, matrix) = term
    check_probability(index, probability)
    if matrix.rows() != matrix.cols() {
      raise InvalidOperatorDimension(matrix.rows(), matrix.cols())
    }
    if matrix.rows() != size {
      raise MixtureWidthMismatch(index, size, matrix.rows())
    }
    if !matrix.coefficients().all(coefficient => coefficient.is_finite()) {
      raise NonFiniteGate(index)
    }
    check_completeness([matrix], size, tolerance)
    let term = probability - correction
    let next = total + term
    correction = next - total - term
    total = next
  }
  if (total - 1.0).abs() > tolerance {
    raise ProbabilitySum(total)
  }
  { name, shape, repr: Mixture(ReadOnlyArray::from_array(terms)), }
}

///|
fn qubit_shape(matrix : @maths.CMat) -> @maths.Shape raise ChannelError {
  let size = matrix.rows()
  if size <= 0 || size != matrix.cols() || (size & (size - 1)) != 0 {
    raise InvalidOperatorDimension(size, matrix.cols())
  }
  try! @maths.Shape::new(Array::make(size.ctz(), 2U))
}

///|
fn check_completeness(
  operators : ArrayView[@maths.CMat],
  size : Int32,
  tolerance : Double,
) -> Unit raise ChannelError {
  for col in 0..<size {
    for other in col..<size {
      let expected = if col == other {
        @maths.Complex::one()
      } else {
        @maths.Complex::zero()
      }
      let residual = (column_overlap(operators, size, col, other) - expected).abs()
      if !(residual <= tolerance) {
        raise IncompleteKraus(col, other, residual)
      }
    }
  }
}

///|
fn column_overlap(
  operators : ArrayView[@maths.CMat],
  size : Int32,
  col : Int32,
  other : Int32,
) -> @maths.Complex {
  let mut sum = @maths.Complex::zero()
  for operator in operators {
    let values = operator.coefficients()
    for row in 0..<size {
      let start = row * size
      sum = sum + values[start + col].conj() * values[start + other]
    }
  }
  sum
}

///|
pub fn Channel::name(self : Channel) -> String {
  self.name
}

///|
pub fn Channel::shape(self : Channel) -> @maths.Shape {
  self.shape
}

///|
pub fn Channel::size(self : Channel) -> Int32 {
  match self.repr {
    Kraus(operators) => operators[0].rows()
    Mixture(terms) => terms[0].1.rows()
  }
}

///|
pub fn Channel::dim(self : Channel) -> Array[UInt32] {
  self.shape.to_array()
}

///|
pub fn Channel::arity(self : Channel) -> Int32 {
  self.shape.length()
}

///|
/// Return the fixed probabilities and matrices of a mixed-unitary channel.
pub fn Channel::mixture_terms(
  self : Channel,
) -> ArrayView[(Double, @maths.CMat)]? {
  match self.repr {
    Mixture(terms) => Some(terms[:])
    Kraus(_) => None
  }
}

///|
/// Iterate over the Kraus matrices. Each unitary in a mixture is scaled by
/// the square root of its probability.
pub fn Channel::kraus_operators(self : Channel) -> Iter[@maths.CMat] {
  match self.repr {
    Kraus(operators) => operators.iter()
    Mixture(terms) =>
      terms
      .iter()
      .map(term => {
        let (probability, matrix) = term
        let scale = probability.sqrt()
        let scaled = try! @maths.Matrix::generate(
          matrix.rows(),
          matrix.cols(),
          (row, col) => matrix.at(row, col).scale(scale),
        )
        scaled
      })
  }
}

///|
/// Borrow each operator as a kernel over local state amplitudes.
pub fn Channel::kernels(self : Channel) -> Iter[&@kernel.LinearKernel] {
  match self.repr {
    Kraus(operators) =>
      operators
      .iter()
      .map(operator => @kernel.DenseKernel::{
        data: operator.coefficients(),
        size: operator.rows(),
      })
    Mixture(terms) =>
      terms
      .iter()
      .map(term => {
        let (probability, matrix) = term
        @kernel.ScaledKernel::{
          scale: probability.sqrt(),
          inner: @kernel.DenseKernel::{
            data: matrix.coefficients(),
            size: matrix.rows(),
          },
        }
      })
  }
}

///|
/// Apply the channel to a square matrix in the channel's basis order.
pub fn Channel::apply(
  self : Channel,
  input : @maths.CMat,
) -> @maths.CMat raise ChannelError {
  let size = self.size()
  if input.rows() != size || input.cols() != size {
    raise InputShapeMismatch(size, input.rows(), input.cols())
  }
  let coefficients = input.coefficients()
  let count = coefficients.length()
  let re = Array::make(count, 0.0)
  let im = Array::make(count, 0.0)
  kraus_map(self).apply({
    input_re: coefficients.map(value => value.re)[:],
    input_im: coefficients.map(value => value.im)[:],
    output_re: re.mut_view(),
    output_im: im.mut_view(),
  })
  let values = Array::makei(count, i => @maths.Complex::new(re[i], im[i]))
  let result = try! @maths.Matrix::from_array(size, size, values)
  result
}

///|
/// Create a single-qubit channel that sends population from the excited state
/// to the ground state with the given probability.
///
/// $$
/// K_0 = \begin{bmatrix}1&0\\0&\sqrt{1-p}\end{bmatrix},\qquad
/// K_1 = \begin{bmatrix}0&\sqrt p\\0&0\end{bmatrix}.
/// $$
pub fn Channel::amplitude_damp(
  probability : Double,
) -> Channel raise ChannelError {
  check_probability(0, probability)
  let zero = @maths.Complex::zero()
  let keep = try! @maths.Matrix::from_array(2, 2, [
    @maths.Complex::one(),
    zero,
    zero,
    @maths.Complex::from_real((1.0 - probability).sqrt()),
  ])
  let decay = try! @maths.Matrix::from_array(2, 2, [
    zero,
    @maths.Complex::from_real(probability.sqrt()),
    zero,
    zero,
  ])
  Channel::kraus([keep, decay], name="AmplitudeDamping")
}

///|
/// Prepare a single wire in its ground state.
///
/// $$K_j=|0\rangle\langle j|.$$
pub fn Channel::reset(dimension : UInt32) -> Channel raise {
  let shape = @maths.Shape::new([dimension])
  let size = shape.size()
  if dimension < 2U {
    raise InvalidOperatorDimension(size, size)
  }
  let operators = ReadOnlyArray::makei(size, digit => {
    @maths.Matrix::generate(size, size, (row, col) => {
      if row == 0 && col == digit {
        @maths.Complex::one()
      } else {
        @maths.Complex::zero()
      }
    })
  })
  { name: "Reset", shape, repr: Kraus(operators), }
}
