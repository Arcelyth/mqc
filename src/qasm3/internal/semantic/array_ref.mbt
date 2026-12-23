///|
/// Describes how a logical index along an array dimension maps to a
/// physical offset in the underlying storage.
priv enum Axis {
  /// Maps logical index `i` to physical offset `i * step`.
  Stride(Int32)
  /// Maps each logical index to an explicitly stored physical offset.
  /// Used for irregular index selections that cannot be represented
  /// by a constant stride.
  Gather(Array[Int32])
}

///|
fn Axis::offset(self : Axis, i : Int32) -> Int32 {
  match self {
    Stride(step) => i * step
    Gather(offsets) => offsets[i]
  }
}

///|
/// Represents an array or a view into an existing array.
pub struct ArrayRef {
  element : Type
  shape : ReadOnlyArray[Int32]
  /// Shared backing storage.
  priv cells : Array[EvalValue?]
  priv offset : Int32
  priv axes : Array[Axis]
}

///|
pub fn ArrayRef::new(
  element : Type,
  shape : ReadOnlyArray[Int32],
  budget : @builder.Budget,
  span : SourceRange,
) -> ArrayRef raise BuildError {
  let layout = @maths.Shape::from_signed(shape[:]) catch {
    _ => raise Invalid(span, "array size exceeds Int32")
  }
  budget.reserve(layout.size(), span)
  let strides = layout.strides() catch {
    _ => raise Invalid(span, "array stride exceeds Int32")
  }
  {
    element,
    shape,
    cells: Array::make(layout.size(), None),
    offset: 0,
    axes: strides.map(i => Stride(i)),
  }
}

///|
/// Selects a single index along an axis, removing that dimension.
///
/// The selected index is translated into a physical offset and added
/// to the view's base offset. The corresponding shape and axis entries
/// are then removed.
pub fn ArrayRef::at(self : ArrayRef, axis : Int32, index : Int32) -> ArrayRef {
  let shape = self.shape.iter().collect()
  let axes = self.axes.copy()
  let offset = self.offset + axes[axis].offset(index)
  ignore(shape.remove(axis))
  ignore(axes.remove(axis))
  { ..self, offset, axes, shape: ReadOnlyArray::from_array(shape), }
}

///|
pub fn ArrayRef::slice(
  self : ArrayRef,
  axis : Int32,
  start : Int32,
  step : Int32,
  count : Int32,
) -> ArrayRef {
  let shape = self.shape.iter().collect()
  let axes = self.axes.copy()
  shape[axis] = count
  let mut offset = self.offset
  match axes[axis] {
    Stride(stride) => {
      offset += start * stride
      axes[axis] = Stride(if count == 1 { 0 } else { stride * step })
    }
    Gather(items) =>
      axes[axis] = Gather(Array::makei(count, i => items[start + i * step]))
  }
  { ..self, offset, axes, shape: ReadOnlyArray::from_array(shape), }
}

///|
/// Creates a gather view along the first axis using an explicit index list.
pub fn ArrayRef::gather(self : ArrayRef, indices : Array[Int32]) -> ArrayRef {
  let shape = self.shape.iter().collect()
  let axes = self.axes.copy()
  shape[0] = indices.length()
  axes[0] = Gather(indices.map(i => self.axes[0].offset(i)))
  { ..self, axes, shape: ReadOnlyArray::from_array(shape), }
}

///|
/// Visit cells in the order in which they appear in this view.
fn ArrayRef::offsets(self : ArrayRef) -> Iter[Int32] {
  let size = self.shape.fold(init=1, (n, dim) => n * dim)
  Int32::until(0, size).map(i => {
    let mut pos = self.offset
    let mut rest = i
    for axis = self.axes.length() - 1; axis >= 0; axis = axis - 1 {
      let n = self.shape[axis]
      pos += self.axes[axis].offset(rest % n)
      rest /= n
    }
    pos
  })
}

///|
/// Checks whether two views overlap in their physical storage.
pub fn ArrayRef::overlaps(self : ArrayRef, other : ArrayRef) -> Bool {
  guard physical_equal(self.cells, other.cells) else { return false }
  let seen = Map([])
  for i in self.offsets() {
    seen[i] = ()
  }
  other.offsets().any(i => seen.contains(i))
}

///|
pub fn ArrayRef::is_uninitialized(self : ArrayRef) -> Bool {
  self.cells.iter().all(v => v is None)
}

///|
/// Reads the scalar element referenced by this view.
pub fn ArrayRef::read(
  self : ArrayRef,
  span : SourceRange,
) -> EvalValue raise BuildError {
  guard self.shape.is_empty() else {
    raise Invalid(span, "expected a scalar value")
  }
  guard self.cells[self.offset] is Some(value) else {
    raise Invalid(span, "read of an uninitialized array element")
  }
  value
}

///|
/// Writes a value to the scalar element referenced by this view.
pub fn ArrayRef::write(
  self : ArrayRef,
  value : EvalValue,
  span : SourceRange,
) -> Unit raise BuildError {
  guard self.shape.is_empty() && value.ty().can_assign_to(self.element) else {
    raise Invalid(span, "incompatible assignment types")
  }
  self.cells[self.offset] = Some(value.coerce(self.element, span))
}

///|
pub fn ArrayRef::copy_from(
  self : ArrayRef,
  other : ArrayRef,
  span : SourceRange,
) -> Unit raise BuildError {
  guard self.element == other.element && self.shape == other.shape else {
    raise Invalid(span, "array element type or dimensions do not match")
  }
  // Save the source before overwriting any shared cells.
  let values = other.offsets().map(i => other.cells[i])
  let source = if physical_equal(self.cells, other.cells) {
    values.collect().iter()
  } else {
    values
  }
  for i in self.offsets() {
    self.cells[i] = source.next().unwrap()
  }
}
