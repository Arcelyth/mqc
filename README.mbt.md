# MQC

MQC is a quantum computing library for MoonBit. Build circuits with standard or
custom gates, simulate state vectors and density matrices, sample ideal or
noisy measurement outcomes, decompose gates, and transform circuits to a chosen gate set. <br> 
MQC also supports importing and exporting OpenQASM 2.0 and 3 programs. 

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

## Gate decomposition

Call `circuit.decompose()` to expand standard gates by one level. For example,
a SWAP becomes three CNOT gates. Use `reps` to repeat the expansion.

To target a specific gate set, add `Arcelyth/mqc/transformer` to `moon.pkg`.
This example rewrites a Bell circuit using only `u` and `cx` gates.

```moonbit
///|
fn main raise {
  let a = @mqc.Qubit(0)
  let b = @mqc.Qubit(1)
  let circuit = @mqc.Circuit::from_op([@mqc.h(a), @mqc.cnot(a, b)])
  let basis = @transformer.BasisGateSet::new().add("u").add("cx")
  let transformed = @transformer.transform_basis(circuit, basis)
  println(transformed)
}
```

`BasisGateSet::add` returns a new set and accepts gate names or gate values.
If MQC has no rule for expressing a gate in the requested basis,
`transform_basis` raises `InvalidGate`.

## Importing and exporting OpenQASM

MQC support importing and exporting [OpenQASM 2 and 3](https://openqasm.com/). You can import `Arcelyth/mqc/qasm2` or `Arcelyth/mqc/qasm3` and call `loads(source)` to build a
circuit or `serialize(circuit)` to write OpenQASM. The exporter uses
3.1 for mixed addressing or `switch` and 3.0 otherwise.
If you already have a syntax tree from `parse(source)`,
call `program.to_circuit()`. <br>

Simple example: 
```moonbit
///|
fn main raise {
  let source =
    #|OPENQASM 3.0;
    #|include "stdgates.inc";
    #|qubit[2] q;
    #|h q[0];
    #|cx q[0], q[1];
    #|bit[2] c = measure q;

  let circuit = @qasm3.loads(source)
  println(circuit)
  println(@qasm3.serialize(circuit))
}
```

## Learn more

[Document](https://arcelyth.github.io/mqc-web/?page=documentation) \[WIP\] <br>
[API changes](./CHANGELOG.md) <br>
[API references](https://arcelyth.github.io/mqc-web/?page=docs) <br>
[API references in mooncakes.io](https://mooncakes.io/docs/Arcelyth/mqc)

## LICENSE
[MIT](./LICENSE)
