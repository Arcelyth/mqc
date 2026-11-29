///|
/// A dense square matrix stored in row-major order.
pub(all) struct DenseKernel {
  data : ArrayView[@maths.Complex]
  size : Int32
}

///|
pub impl LinearKernel for DenseKernel with fn size(self) -> Int32 {
  self.size
}

///|
/// Multiply the matrix by the local input and write all outputs.
pub impl LinearKernel for DenseKernel with fn apply(self, args) {
  let size = self.size
  let data = self.data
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
pub impl UnitaryKernel for DenseKernel with fn adjoint(self) -> &UnitaryKernel {
  let data = Array::makei(self.data.length(), fn(i) {
    self.data[i % self.size * self.size + i / self.size].conj()
  })
  DenseKernel::{ data: data[:], size: self.size, }
}

///|
pub extend DenseKernel with LinearKernel::{size, apply}

///|
pub extend DenseKernel with UnitaryKernel::{adjoint}
