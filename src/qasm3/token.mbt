///|
#derive(Eq)
pub(all) enum TokenKind {
  /// `OPENQASM`
  OPENQASM
  /// `include`
  INCLUDE
  /// `defcalgrammar`
  DEFCALGRAMMAR
  /// `def`
  DEF
  /// `cal`
  CAL
  /// `defcal`
  DEFCAL
  /// `gate`
  GATE
  /// `extern`
  EXTERN
  /// `box`
  BOX
  /// `let`
  LET
  /// `break`
  BREAK
  /// `continue`
  CONTINUE
  /// `if`
  IF
  /// `else`
  ELSE
  /// `end`
  END
  /// `return`
  RETURN
  /// `for`
  FOR
  /// `while`
  WHILE
  /// `switch`
  SWITCH
  /// `case`
  CASE
  /// `default`
  DEFAULT
  /// `in`
  IN
  /// `pragma`, `#pragma`
  PRAGMA
  /// `input`
  INPUT
  /// `output`
  OUTPUT
  /// `const`
  CONST
  /// `readonly`
  READONLY
  /// `mutable`
  MUTABLE
  /// `qreg`
  QREG
  /// `qubit`
  QUBIT
  /// `creg`
  CREG
  /// `bool`
  BOOL
  /// `bit`
  BIT
  /// `int`
  INT
  /// `uint`
  UINT
  /// `float`
  FLOAT
  /// `angle`
  ANGLE
  /// `complex`
  COMPLEX
  /// `array`
  ARRAY
  /// `void`
  VOID
  /// `duration`
  DURATION
  /// `stretch`
  STRETCH
  /// `gphase`
  GPHASE
  /// `inv`
  INV
  /// `pow`
  POW
  /// `ctrl`
  CTRL
  /// `negctrl`
  NEGCTRL
  /// `durationof`
  DURATIONOF
  /// `delay`
  DELAY
  /// `reset`
  RESET
  /// `measure`
  MEASURE
  /// `barrier`
  BARRIER
  /// `imag`
  IMAG
  /// `[`
  LBRACKET
  /// `]`
  RBRACKET
  /// `{`
  LBRACE
  /// `}`
  RBRACE
  /// `(`
  LPAREN
  /// `)`
  RPAREN
  /// `:`
  COLON
  /// `;`
  SEMICOLON
  /// `.`
  DOT
  /// `,`
  COMMA
  /// `=`
  EQUALS
  /// `->`
  ARROW
  /// `+`
  PLUS
  /// `++`
  DOUBLE_PLUS
  /// `-`
  MINUS
  /// `*`
  ASTERISK
  /// `**`
  DOUBLE_ASTERISK
  /// `/`
  SLASH
  /// `%`
  PERCENT
  /// `|`
  PIPE
  /// `||`
  DOUBLE_PIPE
  /// `&`
  AMPERSAND
  /// `&&`
  DOUBLE_AMPERSAND
  /// `^`
  CARET
  /// `@`
  AT
  /// `~`
  TILDE
  /// `!`
  EXCLAMATION_POINT
  /// `==`, `!=`
  EqualityOperator
  /// `+=`, `-=`, `*=`, `/=`, `&=`, `|=`,
  /// `~=`, `^=`, `<<=`, `>>=`, `%=`, `**=`
  CompoundAssignmentOperator
  /// `<`, `<=`, `>`, `>=`
  ComparisonOperator
  /// `<<`, `>>`
  BitshiftOperator
  /// `#dim`
  DIM
  /// `@target`
  AnnotationKeyword
  /// `true`, `false`
  BooleanLiteral
  /// `2im`, `2.5 im`
  ImaginaryLiteral
  /// `0b101`, `0B101`
  BinaryIntegerLiteral
  /// `0o17`
  OctalIntegerLiteral
  /// `42`, `1_000`
  DecimalIntegerLiteral
  /// `0xFF`, `0XFF`
  HexIntegerLiteral
  /// `q`, `θ`, `_result`
  Identifier
  /// `$12`
  HardwareQubit
  /// `.5`, `1.0`, `2e3`
  FloatLiteral
  /// `10ns`, `4dt`
  TimingLiteral
  /// `"10_01"`
  BitstringLiteral
  /// `"stdgates.inc"`, `'stdgates.inc'`
  StringLiteral
  /// `3`, `3.0`
  VersionSpecifier
  /// Text after a pragma or annotation through the end of its line.
  RemainingLineContent
  /// Text between the outer braces of `cal` or `defcal`.
  CalibrationBlock
  /// End of input.
  Eof
}

///|
#derive(Eq)
pub(all) struct Token {
  kind : TokenKind
  start : Int32
  end : Int32
}

///|
/// `header` means whether it’s scanning a defcal header.
fn keyword(s : StringView, header : Bool) -> TokenKind {
  match s {
    "qreg" => QREG
    "qubit" => QUBIT
    "creg" => CREG
    "bool" => BOOL
    "bit" => BIT
    "int" => INT
    "uint" => UINT
    "angle" => ANGLE
    "float" => FLOAT
    "complex" => COMPLEX
    "array" => ARRAY
    "duration" => DURATION
    "measure" => MEASURE
    "delay" => DELAY
    "reset" => RESET
    _ =>
      if header {
        Identifier
      } else {
        match s {
          "OPENQASM" => OPENQASM
          "include" => INCLUDE
          "defcalgrammar" => DEFCALGRAMMAR
          "def" => DEF
          "cal" => CAL
          "defcal" => DEFCAL
          "gate" => GATE
          "extern" => EXTERN
          "box" => BOX
          "let" => LET
          "break" => BREAK
          "continue" => CONTINUE
          "if" => IF
          "else" => ELSE
          "end" => END
          "return" => RETURN
          "for" => FOR
          "while" => WHILE
          "switch" => SWITCH
          "case" => CASE
          "default" => DEFAULT
          "in" => IN
          "pragma" => PRAGMA
          "input" => INPUT
          "output" => OUTPUT
          "const" => CONST
          "readonly" => READONLY
          "mutable" => MUTABLE
          "void" => VOID
          "stretch" => STRETCH
          "gphase" => GPHASE
          "inv" => INV
          "pow" => POW
          "ctrl" => CTRL
          "negctrl" => NEGCTRL
          "durationof" => DURATIONOF
          "barrier" => BARRIER
          "im" => IMAG
          "true" | "false" => BooleanLiteral
          _ => Identifier
        }
      }
  }
}

///|
/// Consume a symbol allowed before the opening brace of a `defcal`.
fn header_symbol(
  s : StringView,
  pos : Int32,
) -> (TokenKind, StringView) raise LexError {
  lexmatch s with longest {
    (re"^\[", after=r) => (LBRACKET, r)
    (re"^\]", after=r) => (RBRACKET, r)
    (re"^\(", after=r) => (LPAREN, r)
    (re"^\)", after=r) => (RPAREN, r)
    (re"^,", after=r) => (COMMA, r)
    (re"^->", after=r) => (ARROW, r)
    (re"^\+", after=r) => (PLUS, r)
    (re"^-", after=r) => (MINUS, r)
    (re"^\*", after=r) => (ASTERISK, r)
    (re"^/", after=r) => (SLASH, r)
    (re"^>>", after=r) => (BitshiftOperator, r)
    (re"^<<", after=r) => (BitshiftOperator, r)
    _ => raise Invalid(pos, "unexpected symbol in defcal header")
  }
}

///|
fn symbol(
  s : StringView,
  pos : Int32,
) -> (TokenKind, StringView) raise LexError {
  lexmatch s with longest {
    (re"^\[", after=r) => (LBRACKET, r)
    (re"^\]", after=r) => (RBRACKET, r)
    (re"^\u{7B}", after=r) => (LBRACE, r)
    (re"^\u{7D}", after=r) => (RBRACE, r)
    (re"^\(", after=r) => (LPAREN, r)
    (re"^\)", after=r) => (RPAREN, r)
    (re"^:", after=r) => (COLON, r)
    (re"^;", after=r) => (SEMICOLON, r)
    (re"^,", after=r) => (COMMA, r)
    (re"^=", after=r) => (EQUALS, r)
    (re"^->", after=r) => (ARROW, r)
    (re"^\+", after=r) => (PLUS, r)
    (re"^\+\+", after=r) => (DOUBLE_PLUS, r)
    (re"^-", after=r) => (MINUS, r)
    (re"^\*", after=r) => (ASTERISK, r)
    (re"^\*\*", after=r) => (DOUBLE_ASTERISK, r)
    (re"^/", after=r) => (SLASH, r)
    (re"^%", after=r) => (PERCENT, r)
    (re"^\|", after=r) => (PIPE, r)
    (re"^\|\|", after=r) => (DOUBLE_PIPE, r)
    (re"^&", after=r) => (AMPERSAND, r)
    (re"^&&", after=r) => (DOUBLE_AMPERSAND, r)
    (re"^\^", after=r) => (CARET, r)
    (re"^@", after=r) => (AT, r)
    (re"^~", after=r) => (TILDE, r)
    (re"^!", after=r) => (EXCLAMATION_POINT, r)
    (re"^==", after=r) => (EqualityOperator, r)
    (re"^!=", after=r) => (EqualityOperator, r)
    (re"^\+=", after=r) => (CompoundAssignmentOperator, r)
    (re"^-=", after=r) => (CompoundAssignmentOperator, r)
    (re"^\*=", after=r) => (CompoundAssignmentOperator, r)
    (re"^/=", after=r) => (CompoundAssignmentOperator, r)
    (re"^&=", after=r) => (CompoundAssignmentOperator, r)
    (re"^\|=", after=r) => (CompoundAssignmentOperator, r)
    (re"^~=", after=r) => (CompoundAssignmentOperator, r)
    (re"^\^=", after=r) => (CompoundAssignmentOperator, r)
    (re"^<<=", after=r) => (CompoundAssignmentOperator, r)
    (re"^>>=", after=r) => (CompoundAssignmentOperator, r)
    (re"^%=", after=r) => (CompoundAssignmentOperator, r)
    (re"^\*\*=", after=r) => (CompoundAssignmentOperator, r)
    (re"^>", after=r) => (ComparisonOperator, r)
    (re"^<", after=r) => (ComparisonOperator, r)
    (re"^>=", after=r) => (ComparisonOperator, r)
    (re"^<=", after=r) => (ComparisonOperator, r)
    (re"^>>", after=r) => (BitshiftOperator, r)
    (re"^<<", after=r) => (BitshiftOperator, r)
    (re"^#pragma", after=r) => (PRAGMA, r)
    (re"^#dim", after=r) => (DIM, r)
    _ => raise Invalid(pos, "unexpected symbol")
  }
}
