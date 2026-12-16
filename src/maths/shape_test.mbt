///|
test "shape copies its extents and computes row-major offsets" {
  let dimensions = [2U, 3U]
  let shape = @maths.Shape::new(dimensions[:])
  dimensions[0] = 1U
  assert_eq(shape.size(), 6)
  assert_eq(shape.strides(), [3, 1])
  assert_eq(shape.offset([1, 2]), Some(5))
}

///|
test "empty shapes can have overflowing strides or subshapes" {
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
