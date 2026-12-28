/// Shor algorithm's MQC implementation
/// See details: https://arxiv.org/abs/quant-ph/9508027

///|
using @mqc {
  x,
  measure,
  type Circuit,
  type Qubit,
  type StateVectorSimulator,
  type MeasurementRecords,
}

///|
const MAX_ATTEMPTS : Int32 = 30

///|
const TEST_NUMBER : Int64 = 15

///|
fn main {
  let _ = try! shor(TEST_NUMBER)
}

///|
fn shor(n : Int64) -> Int64? raise {
  guard n >= 2L else {
    raise @gate.GateError::InvalidGate("n must be greater than 1")
  }
  if n % 2L == 0L {
    print_factor(n, 2L)
    return Some(2L)
  }
  for _ in 0..<MAX_ATTEMPTS {
    let base = @random.int64(limit=n - 2L) + 2L
    let common = gcd(base, n)
    if common > 1L && common < n {
      print_factor(n, common)
      return Some(common)
    }
    if find_factor_from_order(base, n) is Some(factor) {
      print_factor(n, factor)
      return Some(factor)
    }
  }
  println("Failed to factorize \{n}")
  None
}

///|
fn print_factor(n : Int64, factor : Int64) -> Unit {
  let other = n / factor
  let (left, right) = if factor <= other {
    (factor, other)
  } else {
    (other, factor)
  }
  println("\{n} = \{left} * \{right}")
}

///|
fn find_factor_from_order(base : Int64, n : Int64) -> Int64? raise {
  guard quantum_order(base, n) is Some(order) else { return None }
  guard order % 2L == 0L else { return None }
  let half_power = mod_pow(base, order / 2L, n)
  guard half_power != 1L && half_power != n - 1L else { return None }
  let left = gcd(half_power - 1L, n)
  if left > 1L && left < n {
    return Some(left)
  }
  let right = gcd(half_power + 1L, n)
  if right > 1L && right < n {
    return Some(right)
  }
  None
}

///|
/// Build and measure the phase-estimation circuit that finds the order of
/// `base` modulo `n`.
fn quantum_order(base : Int64, n : Int64) -> Int64? raise {
  let target_bits = bit_length(n - 1L)
  let estimate_bits = 2 * target_bits + 1
  let target_wires = qubit_range(0, target_bits)
  let estimate_wires = qubit_range(target_bits, estimate_bits)
  let unitary = multiplication_gate(base, n, target_bits)
  let circuit = Circuit::new(register(estimate_wires, target_wires))
  // The target register starts in |1>, on its least significant wire.
  circuit.append(x(target_wires[target_bits - 1]))
  let phase_estimation = @circuit.qpe(
    unitary,
    target_wires[:],
    estimate_wires[:],
  )
  let full_circuit = circuit.concat(phase_estimation)
  full_circuit.append(measure(estimate_wires, key="phase"))
  let result = StateVectorSimulator::new().run(full_circuit, repetitions=1)
  guard measured_phase(result.records) is Some(bits) else { return None }
  let measured = bits_to_int(bits)
  let denominator = power_of_two(bits.length())
  order_from_phase(measured, denominator, base, n)
}

///|
fn register(first : Array[Qubit], second : Array[Qubit]) -> Array[Qubit] {
  let wires = first.copy()
  wires.append(second)
  wires
}

///|
fn qubit_range(start : Int32, count : Int32) -> Array[Qubit] {
  Array::makei(count, i => Qubit((start + i).reinterpret_as_uint()))
}

///|
/// Build the permutation gate that maps |y> to |base * y mod n>.
fn multiplication_gate(
  base : Int64,
  n : Int64,
  bit_count : Int32,
) -> @gate.Gate raise {
  guard bit_count > 0 && bit_count <= 20 else {
    raise @gate.GateError::InvalidGate("register width is out of range")
  }
  let size = 1 << bit_count
  guard n > 1L && n <= size.to_int64() else {
    raise @gate.GateError::InvalidGate("modulus does not fit the register")
  }
  guard base > 1L && gcd(base, n) == 1L else {
    raise @gate.GateError::InvalidGate("base must be coprime to the modulus")
  }
  let columns = Array::make(size, 0)
  let phases = Array::make(size, @maths.Complex::one())
  for input in 0..<size {
    let output = if input.to_int64() < n {
      (input.to_int64() * base % n).to_int()
    } else {
      input
    }
    columns[output] = input
  }
  @gate.Gate::monomial(
    "MulMod(\{base}, \{n})",
    Array::make(bit_count, 2U),
    columns,
    phases,
  )
}

///|
fn measured_phase(records : MeasurementRecords) -> Array[Int32]? {
  let measurements = records.for_key("phase")
  guard measurements.length() == 1 else { return None }
  let shot = measurements[0]
  guard shot.length() == 1 else { return None }
  Some(shot[0])
}

///|
fn bits_to_int(bits : Array[Int32]) -> Int64 {
  let mut value = 0L
  for bit in bits {
    value = value * 2L + bit.to_int64()
  }
  value
}

///|
fn power_of_two(exponent : Int32) -> Int64 {
  let mut value = 1L
  for _ in 0..<exponent {
    value *= 2L
  }
  value
}

///|
/// Recover an order from a measured phase.
fn order_from_phase(
  measured : Int64,
  denominator : Int64,
  base : Int64,
  n : Int64,
) -> Int64? {
  if measured <= 0L || denominator <= 0L {
    return None
  }
  let mut numerator = measured
  let mut remainder = denominator
  let mut denominator_prev2 = 1L
  let mut denominator_prev1 = 0L
  while remainder != 0L {
    let quotient = numerator / remainder
    let candidate = quotient * denominator_prev1 + denominator_prev2
    denominator_prev2 = denominator_prev1
    denominator_prev1 = candidate
    if candidate >= n {
      break
    }
    if candidate > 0L && mod_pow(base, candidate, n) == 1L {
      return Some(candidate)
    }
    let next = numerator - quotient * remainder
    numerator = remainder
    remainder = next
  }
  None
}

///|
fn gcd(left : Int64, right : Int64) -> Int64 {
  let mut a = left
  let mut b = right
  while b != 0L {
    let remainder = a % b
    a = b
    b = remainder
  }
  a
}

///|
fn mod_pow(base : Int64, exponent : Int64, modulus : Int64) -> Int64 {
  let mut result = 1L % modulus
  let mut factor = base % modulus
  let mut power = exponent
  while power > 0L {
    if power % 2L == 1L {
      result = result * factor % modulus
    }
    factor = factor * factor % modulus
    power /= 2L
  }
  result
}

///|
fn bit_length(value : Int64) -> Int32 {
  let mut remaining = value
  let mut bits = 0
  while remaining > 0L {
    bits += 1
    remaining /= 2L
  }
  bits.max(1)
}
