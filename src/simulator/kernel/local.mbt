///|
/// Map local basis indices to offsets in the full state.
fn local_offsets(
  shape : @maths.Shape,
  strides : Array[Int32],
  targets : Array[Int32],
  local_size : Int32,
) -> Array[Int32] {
  Array::makei(local_size, fn(index) {
    let mut digit_index = index
    let mut offset = 0
    for i = targets.length() - 1; i >= 0; i = i - 1 {
      let wire = targets[i]
      let radix = shape[wire].reinterpret_as_int()
      offset += digit_index % radix * strides[wire]
      digit_index /= radix
    }
    offset
  })
}

///|
/// A local block starts where all target digits are zero.
fn is_local_base(
  base : Int32,
  shape : @maths.Shape,
  strides : Array[Int32],
  targets : Array[Int32],
) -> Bool {
  for wire in targets {
    if base / strides[wire] % shape[wire].reinterpret_as_int() != 0 {
      return false
    }
  }
  true
}

///|
pub fn apply_local(
  re : Array[Double],
  im : Array[Double],
  shape : @maths.Shape,
  strides : Array[Int32],
  kernel : Kernel,
  targets : Array[Int32],
  conjugate~ : Bool = false,
) -> Unit {
  let local_size = kernel.size()
  let offsets = local_offsets(shape, strides, targets, local_size)
  let input_re = Array::make(local_size, 0.0)
  let input_im = Array::make(local_size, 0.0)
  let output_re = Array::make(local_size, 0.0)
  let output_im = Array::make(local_size, 0.0)
  for base in 0..<re.length() {
    if !is_local_base(base, shape, strides, targets) {
      continue
    }
    for j in 0..<local_size {
      input_re[j] = re[base + offsets[j]]
      input_im[j] = if conjugate {
        -im[base + offsets[j]]
      } else {
        im[base + offsets[j]]
      }
    }
    kernel.apply({
      input_re: input_re[:],
      input_im: input_im[:],
      output_re: output_re.mut_view(),
      output_im: output_im.mut_view(),
    })
    for j in 0..<local_size {
      re[base + offsets[j]] = output_re[j]
      im[base + offsets[j]] = if conjugate {
        -output_im[j]
      } else {
        output_im[j]
      }
    }
  }
}
