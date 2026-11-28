///|
test "an arbitrary-rank tensor lays out the last axis fastest" {
  let tensor = @maths.Tensor::generate([2, 1, 3, 2], indices => {
    100 * indices[0] + 10 * indices[2] + indices[3]
  })
  assert_eq(tensor.rank(), 4)
  assert_eq(tensor.shape().to_array(), [2U, 1U, 3U, 2U])
  assert_eq(tensor.length(), 12)
  assert_eq(tensor.get([1, 0, 2, 1]), Some(121))
  assert_eq(tensor.get([1, 0, 3, 0]), None)
  assert_eq(tensor.get([1, 2, 1]), None)
  assert_eq(tensor.to_array(), [
    0, 1, 10, 11, 20, 21, 100, 101, 110, 111, 120, 121,
  ])
}

///|
test "tensor constructors handle scalars and zero extents without overflow" {
  let scalar = @maths.Tensor::generate([], indices => indices.length() + 7)
  assert_eq(scalar.rank(), 0)
  assert_eq(scalar.get([]), Some(7))
  let empty = @maths.Tensor::make([2_147_483_647, 2_147_483_647, 0], 0)
  assert_eq(empty.length(), 0)
  assert_eq(empty.get([0, 0, 0]), None)
  let overflow = try {
    ignore(@maths.Tensor::make([65_536, 65_536], 0))
    None
  } catch {
    error => Some(error)
  }
  assert_true(overflow is Some(TensorVolumeOverflow))
  let invalid_axis = try {
    ignore(@maths.Tensor::make([0, -1], 0))
    None
  } catch {
    error => Some(error)
  }
  assert_true(invalid_axis is Some(NegativeExtent(1, -1)))
}

///|
test "tensor shape, elements, and generated coordinates have independent ownership" {
  let dimensions = [2, 2]
  let elements = [1, 2, 3, 4]
  let tensor = @maths.Tensor::from_array(dimensions[:], elements[:])
  dimensions[0] = 1
  elements[0] = 9
  let exported = tensor.to_array()
  exported[3] = 9
  assert_eq(tensor.shape().to_array(), [2U, 2U])
  assert_eq(tensor.to_array(), [1, 2, 3, 4])
  let coordinates = @maths.Tensor::generate([2, 2], indices => indices)
  assert_eq(coordinates.get([0, 1]), Some([0, 1]))
  assert_eq(coordinates.get([1, 0]), Some([1, 0]))
  let invalid_length = try {
    ignore(@maths.Tensor::from_array([2, 2], [1]))
    None
  } catch {
    error => Some(error)
  }
  assert_true(invalid_length is Some(TensorLengthMismatch(4, 1)))
}

///|
test "checked shapes supply tensor extents and coordinate indexing" {
  let dimensions = [2U, 3U]
  let shape = @maths.Shape::new(dimensions[:])
  dimensions[0] = 1U
  let tensor = @maths.Tensor::from_shape(shape, [0, 1, 2, 3, 4, 5])
  assert_eq(tensor.shape(), shape)
  assert_eq(shape.size(), 6)
  assert_eq(shape.strides(), [3, 1])
  assert_eq(shape.offset([1, 2]), Some(5))
  assert_eq(tensor.get([1, 2]), Some(5))
  let empty = @maths.Shape::new([0U, 65_536U, 65_536U])
  assert_eq(empty.size(), 0)
  assert_eq(empty.offset([0, 0, 0]), None)
  assert_eq(@maths.Shape::new([2U, 0U, 3U]).strides(), [0, 3, 1])
  let selected = Ok(empty.selected_size([1, 2])) catch { error => Err(error) }
  assert_eq(selected, Err(@maths.ShapeError::ShapeSizeOverflow))
  let strides = Ok(empty.strides()) catch { error => Err(error) }
  assert_eq(strides, Err(@maths.ShapeError::ShapeSizeOverflow))
  let invalid = Ok(@maths.Shape::new([2_147_483_648U])) catch {
    error => Err(error)
  }
  assert_eq(invalid, Err(@maths.ShapeError::ExtentOverflow(0, 2_147_483_648U)))
}
