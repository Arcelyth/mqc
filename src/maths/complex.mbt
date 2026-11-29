///|
/// A complex number with double-precision real and imaginary parts.
///
/// $$z = \operatorname{re}(z) + i\operatorname{im}(z)$$
#valtype
#derive(Eq, @debug.Debug)
pub(all) struct Complex {
  re : Double
  im : Double
}

///|
/// Constructs a complex number from its real and imaginary parts.
pub fn Complex::new(re : Double, im : Double) -> Complex {
  { re, im, }
}

///|
/// Embeds a real number in the complex plane.
pub fn Complex::from_real(re : Double) -> Complex {
  { re, im: 0.0, }
}

///|
/// Returns the additive identity.
pub fn Complex::zero() -> Complex {
  Complex::from_real(0.0)
}

///|
/// Returns the multiplicative identity.
pub fn Complex::one() -> Complex {
  Complex::from_real(1.0)
}

///|
/// Returns the phase factor for an angle in radians.
///
/// $$e^{i\theta} = \cos\theta + i\sin\theta$$
pub fn Complex::exp_i(angle : Double) -> Complex {
  { re: @math.cos(angle), im: @math.sin(angle), }
}

///|
/// Returns the complex conjugate.
///
/// $$\overline{a+bi} = a-bi$$
pub fn Complex::conj(self : Complex) -> Complex {
  { re: self.re, im: -self.im, }
}

///|
/// Returns the squared magnitude of this number.
///
/// $$|a+bi|^2 = a^2 + b^2$$
pub fn Complex::abs_squared(self : Complex) -> Double {
  self.re * self.re + self.im * self.im
}

///|
/// Returns the magnitude of this number.
///
/// $$|a+bi| = \sqrt{a^2 + b^2}$$
pub fn Complex::abs(self : Complex) -> Double {
  @math.hypot(self.re, self.im)
}

///|
/// Returns whether both components are finite.
pub fn Complex::is_finite(self : Complex) -> Bool {
  !self.re.is_inf() &&
  !self.re.is_nan() &&
  !self.im.is_inf() &&
  !self.im.is_nan()
}

///|
/// Multiplies both components by a real factor.
///
/// $$s(a+bi) = sa + i(sb)$$
pub fn Complex::scale(self : Complex, factor : Double) -> Complex {
  { re: self.re * factor, im: self.im * factor, }
}

///|
/// Adds two complex numbers component-wise.
pub impl Add for Complex with fn add(self, other) {
  { re: self.re + other.re, im: self.im + other.im, }
}

///|
/// Subtracts two complex numbers component-wise.
pub impl Sub for Complex with fn sub(self, other) {
  { re: self.re - other.re, im: self.im - other.im, }
}

///|
/// Multiplies two complex numbers.
///
/// $$(a+bi)(c+di) = (ac-bd) + i(ad+bc)$$
pub impl Mul for Complex with fn mul(self, other) {
  {
    re: self.re * other.re - self.im * other.im,
    im: self.re * other.im + self.im * other.re,
  }
}

///|
/// Negates both components.
pub impl Neg for Complex with fn neg(self) {
  { re: -self.re, im: -self.im, }
}

///|
pub extend Complex with Add::{add}

///|
pub extend Complex with Sub::{sub}

///|
pub extend Complex with Mul::{mul}

///|
pub extend Complex with Neg::{neg}

///|
pub extend Complex with Eq::{equal, not_equal}

///|
pub extend Complex with @debug.Debug::{to_repr}
