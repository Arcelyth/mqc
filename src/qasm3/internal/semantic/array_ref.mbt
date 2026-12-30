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
/// Both wire and array indices count backwards from the end when negative.
pub fn normalized_index(
  value : Int32,
  size : Int32,
  span : SourceRange,
) -> Int32 raise BuildError {
  guard value >= -size && value < size else {
    raise Invalid(span, "index out of bounds")
  }
  if value < 0 {
    size + value
  } else {
    value
  }
}

///|
pub fn index_set(
  values : Array[(Int32, SourceRange)],
  size : Int32,
  span : SourceRange,
) -> Array[Int32] raise BuildError {
  guard !values.is_empty() else { raise Invalid(span, "empty index set") }
  let seen = Map([])
  for value in values {
    let i = normalized_index(value.0, size, value.1)
    guard !seen.contains(i) else { raise Invalid(value.1, "duplicate index") }
    seen[i] = ()
  }
  seen.keys().collect()
}

///|
/// OpenQASM includes both endpoints. A negative step reverses the defaults.
pub fn slice_range(
  start : (Int32, SourceRange)?,
  step : Int32,
  stop : (Int32, SourceRange)?,
  size : Int32,
  span : SourceRange,
) -> (Int32, Int32) raise BuildError {
  guard step != 0 else { raise Invalid(span, "zero slice step") }
  let first = start
    .map(v => normalized_index(v.0, size, v.1))
    .unwrap_or(if step > 0 { 0 } else { size - 1 })
  let last = stop
    .map(v => normalized_index(v.0, size, v.1))
    .unwrap_or(if step > 0 { size - 1 } else { 0 })
  guard (step > 0 && first <= last) || (step < 0 && first >= last) else {
    raise Invalid(span, "empty slice")
  }
  (first, (last - first) / step + 1)
}

///|
/// Describes how to select elements along an array axis.
pub(all) enum Subscript {
  Single(Int32, SourceRange)
  Range((Int32, SourceRange)?, Int32, (Int32, SourceRange)?, SourceRange)
  Set(Array[(Int32, SourceRange)])
}

///|
fn Axis::slice(
  self : Axis,
  first : Int32,
  step : Int32,
  count : Int32,
) -> (Int32, Axis) {
  match self {
    Stride(stride) =>
      (first * stride, Stride(if count == 1 { 0 } else { stride * step }))
    Gather(indices) =>
      (0, Gather(Array::makei(count, i => indices[first + i * step])))
  }
}

///|
/// Select elements along one or more axes using the provided subscripts.
pub fn ArrayRef::select(
  self : ArrayRef,
  items : ArrayView[Subscript],
  span : SourceRange,
) -> ArrayRef raise BuildError {
  guard items.length() <= self.shape.length() else {
    raise Invalid(span, "too many indices")
  }
  let shape = []
  let axes = []
  let mut offset = self.offset
  for axis, item in items {
    let size = self.shape[axis]
    let source = self.axes[axis]
    match item {
      Single(i, at) => offset += source.offset(normalized_index(i, size, at))
      Set(values) => {
        let indices = index_set(values, size, span)
        shape.push(indices.length())
        axes.push(Gather(indices.map(i => source.offset(i))))
      }
      Range(start, step, stop, at) => {
        let (first, count) = slice_range(start, step, stop, size, at)
        shape.push(count)
        let (shift, axis) = source.slice(first, step, count)
        offset += shift
        axes.push(axis)
      }
    }
  }
  for i in items.length()..<self.shape.length() {
    shape.push(self.shape[i])
    axes.push(self.axes[i])
  }
  { ..self, offset, axes, shape: ReadOnlyArray::from_array(shape), }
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
  self.read_cell(self.offset, span)
}

///|
/// Read one element in view order without constructing a scalar view.
pub fn ArrayRef::read_at(
  self : ArrayRef,
  i : Int32,
  span : SourceRange,
) -> EvalValue raise BuildError {
  guard self.shape.length() == 1 && i >= 0 && i < self.shape[0] else {
    raise Invalid(span, "invalid array iteration index")
  }
  self.read_cell(self.offset + self.axes[0].offset(i), span)
}

///|
fn ArrayRef::read_cell(
  self : ArrayRef,
  offset : Int32,
  span : SourceRange,
) -> EvalValue raise BuildError {
  guard self.cells[offset] is Some(value) else {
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
  self.cells[self.offset] = Some(value.convert(self.element, span))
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
