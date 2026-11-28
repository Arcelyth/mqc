///|
#derive(Eq, @debug.Debug)
pub(all) suberror TensorError {
  NegativeExtent(Int32, Int32)
  TensorVolumeOverflow
  TensorLengthMismatch(Int32, Int32)
}

///|
/// An immutable dense tensor. The last axis varies fastest in storage.
#derive(Eq, @debug.Debug)
struct Tensor[T] {
  shape : Shape
  values : FixedArray[T]
}

///|
fn checked_tensor_shape(
  dimensions : ArrayView[Int32],
) -> Shape raise TensorError {
  Shape::from_signed(dimensions) catch {
    NegativeDimension(axis, extent) => raise NegativeExtent(axis, extent)
    _ => raise TensorVolumeOverflow
  }
}

///|
/// Fills a tensor of the given shape. An empty shape holds one scalar.
pub fn[T] Tensor::make(
  shape : ArrayView[Int32],
  value : T,
) -> Tensor[T] raise TensorError {
  let shape = checked_tensor_shape(shape)
  { shape, values: FixedArray::make(shape.size(), value), }
}

///|
pub fn[T] Tensor::from_array(
  shape : ArrayView[Int32],
  elements : ArrayView[T],
) -> Tensor[T] raise TensorError {
  Tensor::from_shape(checked_tensor_shape(shape), elements)
}

///|
pub fn[T] Tensor::from_shape(
  shape : Shape,
  elements : ArrayView[T],
) -> Tensor[T] raise TensorError {
  let size = shape.size()
  guard size == elements.length() else {
    raise TensorLengthMismatch(size, elements.length())
  }
  { shape, values: FixedArray::makei(size, index => elements[index]), }
}

///|
/// Generates elements in row-major order. The callback receives its own
/// immutable coordinates and runs once for each element.
pub fn[T] Tensor::generate(
  shape : ArrayView[Int32],
  init : (ReadOnlyArray[Int32]) -> T,
) -> Tensor[T] raise TensorError {
  let shape = checked_tensor_shape(shape)
  let size = shape.size()
  let values = FixedArray::makei(size, offset => {
    let mut stride = size
    let indices = ReadOnlyArray::makei(shape.length(), axis => {
      let extent = shape.extent(axis)
      stride /= extent
      offset / stride % extent
    })
    init(indices)
  })
  { shape, values, }
}

///|
pub fn[T] Tensor::rank(self : Tensor[T]) -> Int32 {
  self.shape.length()
}

///|
pub fn[T] Tensor::shape(self : Tensor[T]) -> Shape {
  self.shape
}

///|
pub fn[T] Tensor::length(self : Tensor[T]) -> Int32 {
  self.values.length()
}

///|
pub fn[T] Tensor::get(self : Tensor[T], indices : ArrayView[Int32]) -> T? {
  self.shape.offset(indices).map(offset => self.values[offset])
}

///|
pub fn[T] Tensor::elements(self : Tensor[T]) -> ArrayView[T] {
  self.values[:]
}

///|
pub fn[T] Tensor::to_array(self : Tensor[T]) -> Array[T] {
  self.elements().to_owned()
}

///|
pub extend TensorError with Eq::{equal, not_equal}

///|
pub extend TensorError with @debug.Debug::{to_repr}

///|
pub extend Tensor with Eq::{equal, not_equal}

///|
pub extend Tensor with @debug.Debug::{to_repr}
