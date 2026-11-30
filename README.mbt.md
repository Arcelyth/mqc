# MQC

MQC is a quantum computing library for MoonBit. 
You can build circuits with standard or
custom gates, simulate state vectors and density matrices, and sample ideal or
noisy measurement outcomes.
MQC also supports importing and exporting circuits in OpenQASM 2.0.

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

See more examples [here](https://github.com/Arcelyth/mqc/tree/main/examples). <br> 
You can explore tutorial from [MQC website](https://arcelyth.github.io/mqc-web/?page=getting-started).

## Learn more

[Document](https://arcelyth.github.io/mqc-web/?page=documentation) \[WIP\] <br>
[API changes](./CHANGELOG.md). <br>
[API references in mooncakes.io](https://mooncakes.io/docs/Arcelyth/mqc)

## LICENSE
[MIT](./LICENSE)
