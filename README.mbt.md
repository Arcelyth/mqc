# MQC

Quantum computing library for MoonBit.

## Getting Started

Installation: 
```bash
moon add Arcelyth/mqc
```

A simple example:
```moonbit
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
```

output: 
```text
Circuit:
0: ───h───M("m")───
Results:
m=01100101011011111010
```

See more examples [here](https://github.com/Arcelyth/mqc/tree/main/examples).
See document [here](https://mooncakes.io/docs/Arcelyth/mqc).

## LICENSE
[MIT](./LICENSE)
