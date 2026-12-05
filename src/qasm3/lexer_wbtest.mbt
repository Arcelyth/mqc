///|
fn check_tokens(s : String, expected : Array[TokenKind]) -> Unit raise {
  let ts = lex(s)
  assert_eq(ts.length(), expected.length() + 1)
  let mut last = 0
  for i, k in expected {
    let t = ts[i]
    assert_true(t.kind == k, msg="unexpected token at \{i} in \{s}")
    assert_true(t.start >= last && t.end > t.start)
    last = t.end
  }
  assert_true(
    ts.last() == Some({ kind: Eof, start: s.length(), end: s.length(), }),
  )
}

///|
test "version and keyword boundaries" {
  check_tokens("OPENQASM 3.1; qubit[2] q; qubit2 true false im im1", [
    OPENQASM,
    VersionSpecifier,
    SEMICOLON,
    QUBIT,
    LBRACKET,
    DecimalIntegerLiteral,
    RBRACKET,
    Identifier,
    SEMICOLON,
    Identifier,
    BooleanLiteral,
    BooleanLiteral,
    IMAG,
    Identifier,
  ])
}

///|
test "unicode spans" {
  let s = "𝛼2 量子 θ2 Ⅲ _0"
  check_tokens(s, [Identifier, Identifier, Identifier, Identifier, Identifier])
  let ts = lex(s)
  assert_eq(ts[0].end, 3)
  assert_true(s[ts[1].start:ts[1].end] is "量子")
}

///|
test "numbers" {
  check_tokens("1_2 0B1_0 0o7 0xA_F 1_123e-3 .1e3 123. 145.32e+1_00 .", [
    DecimalIntegerLiteral,
    BinaryIntegerLiteral,
    OctalIntegerLiteral,
    HexIntegerLiteral,
    FloatLiteral,
    FloatLiteral,
    FloatLiteral,
    FloatLiteral,
    DOT,
  ])
  check_tokens("1.2e-3µs 2dt 5 im .3im 1 ms 2\tim", [
    TimingLiteral,
    TimingLiteral,
    ImaginaryLiteral,
    ImaginaryLiteral,
    TimingLiteral,
    ImaginaryLiteral,
  ])
}

///|
test "overlapping symbols" {
  check_tokens("**= ** * >>= >> > -> - ++ + == = != ! @ #dim", [
    CompoundAssignmentOperator,
    DOUBLE_ASTERISK,
    ASTERISK,
    CompoundAssignmentOperator,
    BitshiftOperator,
    ComparisonOperator,
    ARROW,
    MINUS,
    DOUBLE_PLUS,
    PLUS,
    EqualityOperator,
    EQUALS,
    EqualityOperator,
    EXCLAMATION_POINT,
    AT,
    DIM,
  ])
}

///|
test "strings and bitstrings" {
  check_tokens(
    "\"10_01\" include '01'; defcalgrammar \"abc\"; include \"10_\";",
    [
      BitstringLiteral,
      INCLUDE,
      StringLiteral,
      SEMICOLON,
      DEFCALGRAMMAR,
      StringLiteral,
      SEMICOLON,
      INCLUDE,
      StringLiteral,
      SEMICOLON,
    ],
  )
}

///|
test "line mode" {
  let s = "@tag  x  // literal  \r\n#pragma\npragma abc"
  check_tokens(s, [
    AnnotationKeyword,
    RemainingLineContent,
    PRAGMA,
    PRAGMA,
    RemainingLineContent,
  ])
  let t = lex(s)[1]
  assert_true(s[t.start:t.end] is "x  // literal  ")
}

///|
test "cal" {
  let s = "cal /*comment*/ { a {b{c}} d } cal{} bit"
  check_tokens(s, [
    CAL,
    LBRACE,
    CalibrationBlock,
    RBRACE,
    CAL,
    LBRACE,
    RBRACE,
    BIT,
  ])
  let t = lex(s)[2]
  assert_true(s[t.start:t.end] is " a {b{c}} d ")
}

///|
test "defcal restricted mode" {
  check_tokens("defcal measure(angle[32] a) $0 -> bit {play({a});} reset", [
    DEFCAL,
    MEASURE,
    LPAREN,
    ANGLE,
    LBRACKET,
    DecimalIntegerLiteral,
    RBRACKET,
    Identifier,
    RPAREN,
    HardwareQubit,
    ARROW,
    BIT,
    LBRACE,
    CalibrationBlock,
    RBRACE,
    RESET,
  ])
  check_tokens("defcal gate(1ns, true, 3im) q {}", [
    DEFCAL,
    Identifier,
    LPAREN,
    DecimalIntegerLiteral,
    Identifier,
    COMMA,
    Identifier,
    COMMA,
    DecimalIntegerLiteral,
    Identifier,
    RPAREN,
    Identifier,
    LBRACE,
    RBRACE,
  ])
}

///|
test "comments and empty input" {
  check_tokens(" //abc\n /**/ /*c*/ x /*a*/ y", [Identifier, Identifier])
  check_tokens("", [])
}

///|
test "invalid inputs" {
  for
    s in [
      "cal {", "cal {a{b}", "cal x", "defcal f", "OPENQASM ", "/*", "?", "''", "defcal foo(%) {}",
      "🙂",
    ] {
    let failed = try {
      ignore(lex(s))
      false
    } catch {
      Invalid(_, _) => true
    }
    assert_true(failed, msg=s)
  }
}

///|
test "read a token using its span" {
  let source = "OPENQASM 3.1; qubit[2] q;"
  let tokens = lex(source)
  let t = tokens[1]
  assert_true(t.kind == VersionSpecifier)
  assert_true(source[t.start:t.end] is "3.1")
}

///|
test "deeply nested calibration" {
  let body = "{".repeat(10000) + "}".repeat(10000)
  check_tokens("cal {" + body + "}", [CAL, LBRACE, CalibrationBlock, RBRACE])
}
