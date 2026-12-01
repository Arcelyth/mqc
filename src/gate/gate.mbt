///|
/// A unitary operation on ordered wires.
pub enum Gate {
  Standard(StandardGate)
  Dense(label~ : String, shape~ : @maths.Shape, matrix~ : @maths.CMat)
  Monomial(
    label~ : String,
    shape~ : @maths.Shape,
    columns~ : ReadOnlyArray[Int32],
    phases~ : ReadOnlyArray[@maths.Complex],
  )
  Controlled(
    label~ : String,
    shape~ : @maths.Shape,
    target~ : Gate,
    offset~ : Int32,
  )
}

///|
pub type UnitaryGate = Gate

///|
pub fn Gate::standard(gate : StandardGate) -> Gate {
  Standard(gate)
}

///|
pub fn Gate::parameters(self : Gate) -> Array[@parameter.Parameter] {
  match self {
    Standard(gate) => gate.parameters()
    Controlled(target~, ..) => target.parameters()
    Dense(..) | Monomial(..) => []
  }
}

///|
pub fn Gate::assign_parameters(
  self : Gate,
  bindings : Map[@parameter.Parameter, @parameter.ParamExpr],
) -> Gate raise @parameter.ParameterError {
  match self {
    Standard(gate) => Standard(gate.assign_parameters(bindings))
    Controlled(label~, shape~, target~, offset~) =>
      Controlled(
        label~,
        shape~,
        target=target.assign_parameters(bindings),
        offset~,
      )
    Dense(..) | Monomial(..) => self
  }
}

///|
pub fn Gate::name(self : Gate) -> String {
  match self {
    Standard(gate) => gate.name()
    Dense(label~, ..) | Monomial(label~, ..) | Controlled(label~, ..) => label
  }
}

///|
pub fn Gate::shape(self : Gate) -> @maths.Shape {
  match self {
    Standard(gate) => gate.shape()
    Dense(shape~, ..) | Monomial(shape~, ..) | Controlled(shape~, ..) => shape
  }
}

///|
pub fn Gate::dim(self : Gate) -> Array[UInt32] {
  self.shape().to_array()
}

///|
pub fn Gate::arity(self : Gate) -> Int32 {
  self.shape().length()
}

///|
pub fn Gate::size(self : Gate) -> Int32 {
  self.shape().size()
}

///|
pub impl Debug for Gate with fn to_repr(self) {
  Debug::to_repr((self.name(), self.dim()))
}

///|
pub extend Gate with Debug::{to_repr}

///|
/// Extract a column permutation and coefficients from an exact monomial matrix.
pub fn monomial_entries(
  matrix : @maths.CMat,
) -> (ReadOnlyArray[Int32], ReadOnlyArray[@maths.Complex])? {
  let size = matrix.rows()
  guard matrix.cols() == size else { return None }
  let values = matrix.coefficients()
  let columns = Array::make(size, -1)
  let phases = Array::make(size, @maths.Complex::zero())
  let seen = Array::make(size, false)
  for row in 0..<size {
    for col in 0..<size {
      let value = values[row * size + col]
      if value.re != 0.0 || value.im != 0.0 {
        if columns[row] >= 0 {
          return None
        }
        columns[row] = col
        phases[row] = value
      }
    }
    let col = columns[row]
    if col < 0 || seen[col] {
      return None
    }
    seen[col] = true
  }
  Some((ReadOnlyArray::from_array(columns), ReadOnlyArray::from_array(phases)))
}
