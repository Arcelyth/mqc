///|
using @mqc {h, measure, type Circuit, type Qubit, type StateVectorSimulator}

///|
fn main raise {
  let qubit = Qubit(0)
  let circuit = Circuit::from_op([h(qubit), measure([qubit], key="m")])
  println("Circuit:")
  println(circuit)

  let simulator = StateVectorSimulator::new()
  let result = simulator.run(circuit, repetitions=20)
  println("Results:")
  println(result)
}
