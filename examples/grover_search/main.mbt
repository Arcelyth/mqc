/// Grover search's MQC implementation. 
/// See details: https://arxiv.org/abs/quant-ph/9605043

///|
using @mqc {
  h,
  x,
  measure,
  type Circuit,
  type Gate,
  type Instruction,
  type Qubit,
  type StateVectorSimulator,
}

///|
fn main raise {
  let a = Qubit(0)
  let b = Qubit(1)
  let c = Qubit(2)
  let qubits = [a, b, c]

  // CCZ flips the sign of 111. Flipping the middle bit before and after
  // CCZ makes the oracle mark 101 instead.
  let ccz = Instruction::new(Gate(Gate::standard(CCZ)), qubits)
  let oracle = Circuit::from_op([x(b), ccz, x(b)])
  let iteration = @circuit.grover_operator(oracle, qubits[:])

  // Start with all eight outcomes equally likely. Two iterations give
  // the marked outcome about a 95% chance on each shot.
  let search = Circuit::from_op([h(a), h(b), h(c)])
  search.for_loop(2, iteration)
  search.append(measure(qubits, key="answer"))

  let shots = 1000
  let result = StateVectorSimulator::new(seed=7).run(search, repetitions=shots)
  let mut answer = ""
  let mut best = 0
  for bits, count in result.records.histogram("answer") {
    if count > best {
      answer = bits.iter().map(bit => bit.to_string()).join("")
      best = count
    }
  }
  println("Most frequent result: \{answer} (\{best} of \{shots} shots)")
}
