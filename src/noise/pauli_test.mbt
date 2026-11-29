///|
test "Pauli noise channels assign the total error probability to the requested gates" {
  let cases = [
    (
      @noise.bit_flip(0.375),
      [
        (@gate.StandardGate::I.matrix(), 0.625),
        (@gate.StandardGate::X.matrix(), 0.375),
      ],
    ),
    (
      @noise.phase_flip(0.375),
      [
        (@gate.StandardGate::I.matrix(), 0.625),
        (@gate.StandardGate::Z.matrix(), 0.375),
      ],
    ),
    (
      @noise.depolarize(0.375),
      [
        (@gate.StandardGate::I.matrix(), 0.625),
        (@gate.StandardGate::X.matrix(), 0.125),
        (@gate.StandardGate::Y.matrix(), 0.125),
        (@gate.StandardGate::Z.matrix(), 0.125),
      ],
    ),
  ]
  for (channel, expected) in cases {
    let terms = channel.mixture_terms().unwrap()
    assert_eq(terms.iter().map(term => (term.1, term.0)).collect(), expected)
  }
}
