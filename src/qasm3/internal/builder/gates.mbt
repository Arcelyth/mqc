///|
pub(all) enum Primitive {
  Unitary(@gate.Gate)
  Phase(Double)
}

///|
pub(all) struct CircuitGate {
  params : Int32
  qubits : Int32
  body : CircuitGateBody
}

///|
pub(all) enum CircuitGateBody {
  Native((Array[Double]) -> Primitive raise)
  Defined(Array[BodyCall])
}

///|
fn fixed(gate : @gate.StandardGate) -> CircuitGate {
  let op = Primitive::Unitary(@gate.Gate::standard(gate))
  { params: 0, qubits: gate.shape().length(), body: Native(_ => op), }
}

///|
fn rotation(
  qubits : Int32,
  make : (Double) -> @gate.StandardGate,
) -> CircuitGate {
  {
    params: 1,
    qubits,
    body: Native(a => Unitary(@gate.Gate::standard(make(a[0])))),
  }
}

///|
/// MQC's U matrix uses cos and sin of half the first angle. Multiply by the
/// phase required by the OpenQASM gate before applying any control modifiers.
fn phased_u(
  name : String,
  t : Double,
  p : Double,
  l : Double,
  phase : Double,
) -> Primitive raise {
  let gate = @gate.StandardGate::U(t, p, l)
  if phase == 0 {
    return Unitary(@gate.Gate::standard(gate))
  }
  let factor = @maths.Complex::exp_i(phase)
  let data = gate.matrix().to_array().map(z => factor * z)
  Unitary(@gate.Gate::unitary(name, [2U], data))
}

///|
/// See https://openqasm.com/versions/3.1/language/gates.html#built-in-gates
pub let builtin_gates : Array[(String, CircuitGate)] = [
  (
    "U",
    {
      params: 3,
      qubits: 1,
      body: Native(a => phased_u("U", a[0], a[1], a[2], a[0] / 2)),
    },
  ),
  ("gphase", { params: 1, qubits: 0, body: Native(a => Phase(a[0])), }),
]

///|
/// The gates made available by `include "stdgates.inc";`.
pub let standard_gates : Array[(String, CircuitGate)] = [
  ("id", fixed(I)),
  ("x", fixed(X)),
  ("y", fixed(Y)),
  ("z", fixed(Z)),
  ("h", fixed(H)),
  ("s", fixed(S)),
  ("sdg", fixed(Sdg)),
  ("t", fixed(T)),
  ("tdg", fixed(Tdg)),
  ("sx", fixed(SX)),
  ("cx", fixed(CX)),
  ("CX", fixed(CX)),
  ("cy", fixed(CY)),
  ("cz", fixed(CZ)),
  ("ch", fixed(CH)),
  ("swap", fixed(Swap)),
  ("cswap", fixed(CSwap)),
  ("ccx", fixed(CCX)),
  ("p", rotation(1, t => Phase(t))),
  ("phase", rotation(1, t => Phase(t))),
  ("u1", rotation(1, t => Phase(t))),
  ("rx", rotation(1, t => RX(t))),
  ("ry", rotation(1, t => RY(t))),
  ("rz", rotation(1, t => RZ(t))),
  ("cp", rotation(2, t => CPhase(t))),
  ("cphase", rotation(2, t => CPhase(t))),
  ("crx", rotation(2, t => CRX(t))),
  ("cry", rotation(2, t => CRY(t))),
  ("crz", rotation(2, t => CRZ(t))),
  (
    "cu",
    {
      params: 4,
      qubits: 2,
      body: Native(a => {
        Unitary(@gate.Gate::standard(CU(a[0], a[1], a[2], a[3])))
      }),
    },
  ),
  (
    "u2",
    {
      params: 2,
      qubits: 1,
      body: Native(a => {
        phased_u("u2", @math.PI / 2, a[0], a[1], -a[0] / 2 - a[1] / 2)
      }),
    },
  ),
  (
    "u3",
    {
      params: 3,
      qubits: 1,
      body: Native(a => phased_u("u3", a[0], a[1], a[2], -a[1] / 2 - a[2] / 2)),
    },
  ),
]
