///|
#derive(Eq, @debug.Debug)
pub(all) suberror ShapeError {
  NegativeDimension(Int32, Int32)
  ExtentOverflow(Int32, UInt32)
  ShapeSizeOverflow
  InvalidBasis(Int32)
  DuplicateQid(Int32)
}

///|
#derive(Eq, @debug.Debug)
pub struct Shape {
  priv dimensions : ReadOnlyArray[UInt32]
}

///|
pub fn Shape::new(dimensions : ArrayView[UInt32]) -> Shape raise ShapeError {
  validate_dimensions(dimensions)
  { dimensions: ReadOnlyArray::from_array(dimensions), }
}

///|
pub fn Shape::from_signed(
  dimensions : ArrayView[Int32],
) -> Shape raise ShapeError {
  let extents = ReadOnlyArray::makei(dimensions.length(), axis => {
    let dimension = dimensions[axis]
    guard dimension >= 0 else { raise NegativeDimension(axis, dimension) }
    dimension.reinterpret_as_uint()
  })
  validate_dimensions(extents[:])
  { dimensions: extents, }
}

///|
fn validate_dimensions(dimensions : ArrayView[UInt32]) -> Unit raise ShapeError {
  let max_extent = @int.MAX_VALUE.reinterpret_as_uint()
  let mut empty = false
  for axis, dimension in dimensions {
    guard dimension <= max_extent else { raise ExtentOverflow(axis, dimension) }
    empty = empty || dimension == 0U
  }
  if !empty {
    let mut size = 1
    for dimension in dimensions {
      size = checked_product(size, dimension.reinterpret_as_int())
    }
  }
}

///|
fn checked_product(size : Int32, dimension : Int32) -> Int32 raise ShapeError {
  guard size <= @int.MAX_VALUE / dimension else { raise ShapeSizeOverflow }
  size * dimension
}

///|
pub fn Shape::size(self : Shape) -> Int32 {
  if self.dimensions.contains(0U) {
    return 0
  }
  self.dimensions
  .fold(init=1U, (size, dimension) => size * dimension)
  .reinterpret_as_int()
}

///|
/// Multiply the dimensions of the selected wires. Empty targets give one.
/// Reject out-of-range and repeated targets.
pub fn Shape::selected_size(
  self : Shape,
  targets : Array[Int32],
) -> Int32 raise ShapeError {
  let seen = Array::make(self.length(), false)
  let mut empty = false
  for wire in targets {
    if wire < 0 || wire >= self.length() {
      raise InvalidBasis(wire)
    }
    if seen[wire] {
      raise DuplicateQid(wire)
    }
    seen[wire] = true
    empty = empty || self[wire] == 0U
  }
  if empty {
    return 0
  }
  let mut size = 1
  for wire in targets {
    size = checked_product(size, self.extent(wire))
  }
  size
}

///|
pub fn Shape::length(self : Shape) -> Int32 {
  self.dimensions.length()
}

///|
fn Shape::extent(self : Shape, index : Int32) -> Int32 {
  self[index].reinterpret_as_int()
}

///|
#alias("_[_]")
pub fn Shape::get(self : Shape, index : Int32) -> UInt32 {
  self.dimensions[index]
}

///|
pub fn Shape::to_array(self : Shape) -> Array[UInt32] {
  self.dimensions[:].to_owned()
}

///|
/// Returns row-major strides. Raises if a stride exceeds the index range.
pub fn Shape::strides(self : Shape) -> Array[Int32] raise ShapeError {
  let strides = Array::make(self.length(), 1)
  let mut stride = 1
  for i = self.length() - 1; i >= 0; i = i - 1 {
    strides[i] = stride
    if i > 0 {
      let dimension = self.extent(i)
      stride = if dimension == 0 {
        0
      } else {
        checked_product(stride, dimension)
      }
    }
  }
  strides
}

///|
/// Returns the row-major offset of valid coordinates.
pub fn Shape::offset(self : Shape, indices : ArrayView[Int32]) -> Int32? {
  guard indices.length() == self.length() && !self.dimensions.contains(0U) else {
    return None
  }
  let mut offset = 0
  for axis, index in indices {
    let dimension = self.extent(axis)
    guard index >= 0 && index < dimension else { return None }
    offset = offset * dimension + index
  }
  Some(offset)
}

///|
pub extend Shape with Eq::{equal, not_equal}

///|
pub extend Shape with @debug.Debug::{to_repr}

///|
pub extend ShapeError with Eq::{equal, not_equal}

///|
pub extend ShapeError with @debug.Debug::{to_repr}
