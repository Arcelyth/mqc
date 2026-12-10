///|
#derive(Eq)
priv enum RegisterKind {
  Quantum
  Classical
}

///|
priv struct Register {
  name : String
  kind : RegisterKind
  start : Int32
  size : Int32
}

///|
priv struct Operand {
  register : Register
  index : Int32?
}

///|
fn qubit(index : Int32) -> @circuit.Qubit {
  @circuit.QubitId(index.reinterpret_as_uint())
}

///|
fn clbit(index : Int32) -> @circuit.Clbit {
  @circuit.ClbitId(index.reinterpret_as_uint())
}

///|
#inline
fn Operand::width(self : Operand) -> Int32 {
  if self.index is None {
    self.register.size
  } else {
    1
  }
}

///|
#inline
fn Operand::at(self : Operand, index : Int32) -> Int32 {
  self.register.start + self.index.unwrap_or(index)
}

///|
fn broadcast_width(
  operands : Array[Operand],
  span : Span,
) -> Int32 raise Qasm2Error {
  let mut width = None
  for operand in operands {
    if operand.index is None {
      let size = operand.register.size
      guard width.unwrap_or(size) == size else {
        raise span.error("register operands must have the same size")
      }
      width = Some(size)
    }
  }
  width.unwrap_or(1)
}

///|
let reset_channel : @qinfo.Channel = try! @qinfo.Channel::reset(2U)

///|
#inline
fn bit_key(register : String, index : Int32) -> String {
  "\{register}[\{index}]"
}

///|
priv struct RegisterEquals {
  register : Register
  expected : String
}

///|
impl @circuit.Condition for RegisterEquals with fn evaluate(self, records) {
  let length = self.expected.length()
  if length > self.register.size && self.expected != "0" {
    return false
  }
  for i in 0..<self.register.size {
    let digit = records.latest(bit_key(self.register.name, i))[0] catch {
        @circuit.CircuitError::InvalidCondition(_) => 0
        error => raise error
      }
    let expected = if i < length &&
      self.expected.get_char(length - i - 1) == Some('1') {
      1
    } else {
      0
    }
    if digit != expected {
      return false
    }
  }
  true
}

///|
impl @circuit.Condition for RegisterEquals with fn name(self) {
  "\{self.register.name} == 0b\{self.expected}"
}

///|
impl @circuit.Condition for RegisterEquals with fn register_equality(self) {
  let r = self.register
  Some({
    name: r.name,
    bits: ReadOnlyArray::makei(r.size, i => clbit(r.start + i)),
    // The parser stores the comparison literal in base two.
    value: try! @string.parse_bigint(self.expected, radix=2),
  })
}
