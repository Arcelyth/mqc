///|
fn main {
  try! run_qasm()
}

///|
fn run_qasm() -> Unit raise {
  let source =
    #|OPENQASM 3.0;
    #|include "stdgates.inc";
    #|qubit q;
    #|h q;
    #|bit before = measure q;
    #|if (before) {
    #|  x q;
    #|}
    #|bit after = measure q;
  let circuit = @qasm3.loads(source)
  let simulator = @mqc.StateVectorSimulator::new(seed=7)
  let result = simulator.run(circuit, repetitions=10)
  println(circuit)
  println(result.records)
}
