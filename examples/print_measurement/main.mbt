///|
using @mqc {x, h, measure, type Circuit, type Qubit, type StateVectorSimulator}

///|
fn main {
  try! print_measurement()
}

///|
fn print_measurement() -> Unit raise {
  let a = Qubit(0)
  let c = Circuit::from_op([x(a), h(a), measure([a])])

  let simulator = StateVectorSimulator::new()
  println("Circuit:")
  println(c)

  let result = simulator.run(c, repetitions=20)
  println("Results:")
  println(result)
}
