///|
/// Offsets use UTF-16 code units with an exclusive end.
/// Line and column numbers start at one.
#derive(Eq, Debug)
priv struct Span {
  start : Int32
  end : Int32
  line : Int32
  column : Int32
}

///|
fn Span::error(self : Span, message : String) -> Qasm2Error {
  Parse(message~, line=self.line, column=self.column)
}

///|
#derive(Eq, Debug)
priv enum TokenKind {
  OpenQasm
  Include
  Qreg
  Creg
  Gate
  Opaque
  Measure
  Reset
  If
  Barrier
  U
  CX
  Pi
  Sin
  Cos
  Tan
  Exp
  Ln
  Sqrt
  Identifier
  Integer
  Real
  Path
  LeftParen
  RightParen
  LeftBracket
  RightBracket
  LeftBrace
  RightBrace
  Semicolon
  Comma
  Plus
  Minus
  Star
  Slash
  Caret
  Arrow
  EqualEqual
  Eof
}

///|
#warnings("-unused_value")
#derive(Eq, Debug)
priv struct Token {
  kind : TokenKind
  span : Span
}

///|
fn Token::is_gate(self : Token) -> Bool {
  self.kind == U || self.kind == CX || self.kind == Identifier
}

///|
priv struct Lexer {
  source : String
  mut offset : Int32
  mut line : Int32
  mut column : Int32
  mut lookahead : Token?
}

///|
fn Lexer::new(source : String) -> Lexer {
  { source, offset: 0, line: 1, column: 1, lookahead: None, }
}

///|
fn Lexer::peek(self : Lexer) -> Token raise Qasm2Error {
  if self.lookahead is Some(token) {
    return token
  }
  let token = self.read_token()
  self.lookahead = Some(token)
  token
}

///|
fn Lexer::next(self : Lexer) -> Token raise Qasm2Error {
  let token = self.peek()
  self.lookahead = None
  token
}

///|
fn Lexer::current(self : Lexer) -> Char? {
  self.source.get_char(self.offset)
}

///|
fn Lexer::advance(self : Lexer, c : Char) -> Unit {
  self.offset += if c.to_int() >= 0x10000 { 2 } else { 1 }
  if c == '\r' || c == '\n' {
    if c == '\r' && self.current() is Some('\n') {
      self.offset += 1
    }
    self.line += 1
    self.column = 1
  } else {
    self.column += 1
  }
}

///|
fn Lexer::eat(self : Lexer, expected : Char) -> Bool {
  if self.current() is Some(c) && c == expected {
    self.advance(c)
    true
  } else {
    false
  }
}

///|
fn Lexer::skip_while(self : Lexer, accepts : (Char) -> Bool) -> Unit {
  while self.current() is Some(c) && accepts(c) {
    self.advance(c)
  }
}

///|
fn Lexer::skip_trivia(self : Lexer) -> Unit {
  while true {
    self.skip_while(Char::is_ascii_whitespace)
    guard self.current() is Some('/') &&
      self.source.get_char(self.offset + 1) is Some('/') else {
      break
    }
    self.skip_while(c => c != '\r' && c != '\n')
  }
}

///|
fn lexical_error(span : Span, message : String) -> Qasm2Error {
  Lex(message~, line=span.line, column=span.column)
}

///|
fn Lexer::read_token(self : Lexer) -> Token raise Qasm2Error {
  self.skip_trivia()
  let start = self.offset
  let span = { start, end: start, line: self.line, column: self.column, }
  let kind = match self.current() {
    Some(c) if c.is_ascii_alphabetic() => self.read_word(span)
    Some(c) if c.is_ascii_digit() || c == '.' => self.read_number(span, c)
    Some(c) => {
      self.advance(c)
      self.read_symbol(span, c)
    }
    None => Eof
  }
  { kind, span: { ..span, end: self.offset, }, }
}

///|
fn is_word_char(c : Char) -> Bool {
  c.is_ascii_alphabetic() || c.is_ascii_digit() || c == '_'
}

///|
fn Lexer::read_word(self : Lexer, span : Span) -> TokenKind raise Qasm2Error {
  self.skip_while(is_word_char)
  let word = self.source[span.start:self.offset]
  match word {
    "OPENQASM" => OpenQasm
    "include" => Include
    "qreg" => Qreg
    "creg" => Creg
    "gate" => Gate
    "opaque" => Opaque
    "measure" => Measure
    "reset" => Reset
    "if" => If
    "barrier" => Barrier
    "U" => U
    "CX" => CX
    "pi" => Pi
    "sin" => Sin
    "cos" => Cos
    "tan" => Tan
    "exp" => Exp
    "ln" => Ln
    "sqrt" => Sqrt
    _ => {
      guard self.source.get_char(span.start) is Some(c) &&
        c.is_ascii_lowercase() else {
        raise lexical_error(
          span, "identifiers must start with a lowercase letter",
        )
      }
      Identifier
    }
  }
}

///|
fn Lexer::read_number(
  self : Lexer,
  span : Span,
  first : Char,
) -> TokenKind raise Qasm2Error {
  self.skip_while(Char::is_ascii_digit)
  let real = self.eat('.')
  if real {
    let fraction = self.offset
    self.skip_while(Char::is_ascii_digit)
    if first == '.' && self.offset == fraction {
      raise lexical_error(span, "expected digits after the decimal point")
    }
    self.read_exponent(span)
  } else if first == '0' && self.offset - span.start > 1 {
    raise lexical_error(span, "integers cannot have leading zeros")
  }
  if self.current() is Some(c) && (is_word_char(c) || c == '.') {
    raise lexical_error(span, "invalid numeric literal")
  }
  if real {
    Real
  } else {
    Integer
  }
}

///|
fn Lexer::read_exponent(self : Lexer, span : Span) -> Unit raise Qasm2Error {
  guard self.eat('e') || self.eat('E') else { return }
  ignore(self.eat('+') || self.eat('-'))
  guard self.current() is Some(c) && c.is_ascii_digit() else {
    raise lexical_error(span, "expected digits in the exponent")
  }
  self.skip_while(Char::is_ascii_digit)
}

///|
fn Lexer::read_symbol(
  self : Lexer,
  span : Span,
  c : Char,
) -> TokenKind raise Qasm2Error {
  match c {
    '(' => LeftParen
    ')' => RightParen
    '[' => LeftBracket
    ']' => RightBracket
    '{' => LeftBrace
    '}' => RightBrace
    ';' => Semicolon
    ',' => Comma
    '+' => Plus
    '-' => if self.eat('>') { Arrow } else { Minus }
    '*' => Star
    '/' => Slash
    '^' => Caret
    '=' => {
      guard self.eat('=') else { raise lexical_error(span, "expected '=='") }
      EqualEqual
    }
    '"' => self.read_path(span)
    _ => raise lexical_error(span, "unexpected character \{c}")
  }
}

///|
fn Lexer::read_path(self : Lexer, span : Span) -> TokenKind raise Qasm2Error {
  self.skip_while(c => c != '"' && c != '\r' && c != '\n')
  guard self.eat('"') else {
    raise lexical_error(span, "unterminated include path")
  }
  Path
}
