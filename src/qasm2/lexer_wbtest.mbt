///|
test "OpenQASM 2 statement tokens and operators" {
  let source =
    #|OPENQASM 2.0;
    #|include "qelib1.inc";
    #|qreg q[2];
    #|creg c[2];
    #|if(c==0) CX q[0],q[1];
    #|measure q -> c;
  let lexer = Lexer::new(source)
  let expected : Array[(TokenKind, StringView)] = [
    (OpenQasm, "OPENQASM"),
    (Real, "2.0"),
    (Semicolon, ";"),
    (Include, "include"),
    (Path, "\"qelib1.inc\""),
    (Semicolon, ";"),
    (Qreg, "qreg"),
    (Identifier, "q"),
    (LeftBracket, "["),
    (Integer, "2"),
    (RightBracket, "]"),
    (Semicolon, ";"),
    (Creg, "creg"),
    (Identifier, "c"),
    (LeftBracket, "["),
    (Integer, "2"),
    (RightBracket, "]"),
    (Semicolon, ";"),
    (If, "if"),
    (LeftParen, "("),
    (Identifier, "c"),
    (EqualEqual, "=="),
    (Integer, "0"),
    (RightParen, ")"),
    (CX, "CX"),
    (Identifier, "q"),
    (LeftBracket, "["),
    (Integer, "0"),
    (RightBracket, "]"),
    (Comma, ","),
    (Identifier, "q"),
    (LeftBracket, "["),
    (Integer, "1"),
    (RightBracket, "]"),
    (Semicolon, ";"),
    (Measure, "measure"),
    (Identifier, "q"),
    (Arrow, "->"),
    (Identifier, "c"),
    (Semicolon, ";"),
    (Eof, ""),
  ]
  for (kind, text) in expected {
    let token = lexer.next()
    assert_eq(token.kind, kind)
    assert_eq(source[token.span.start:token.span.end], text)
  }
}

///|
test "keywords, identifiers, and real literals" {
  let source = "gate opaque barrier reset U pi sin cos tan exp ln sqrt qreg1 cR_0 { } + - * / ^ .5E-2 1. 00.5 1.0e+2"
  let lexer = Lexer::new(source)
  let expected : Array[(TokenKind, StringView)] = [
    (Gate, "gate"),
    (Opaque, "opaque"),
    (Barrier, "barrier"),
    (Reset, "reset"),
    (U, "U"),
    (Pi, "pi"),
    (Sin, "sin"),
    (Cos, "cos"),
    (Tan, "tan"),
    (Exp, "exp"),
    (Ln, "ln"),
    (Sqrt, "sqrt"),
    (Identifier, "qreg1"),
    (Identifier, "cR_0"),
    (LeftBrace, "{"),
    (RightBrace, "}"),
    (Plus, "+"),
    (Minus, "-"),
    (Star, "*"),
    (Slash, "/"),
    (Caret, "^"),
    (Real, ".5E-2"),
    (Real, "1."),
    (Real, "00.5"),
    (Real, "1.0e+2"),
    (Eof, ""),
  ]
  for (kind, text) in expected {
    let token = lexer.next()
    assert_eq(token.kind, kind)
    assert_eq(source[token.span.start:token.span.end], text)
  }
}

///|
test "peek and next agree on spans after comments and CRLF" {
  let lexer = Lexer::new("// note\r\n  \"𝛑//\";\r\nqreg// end")
  let path = lexer.peek()
  assert_eq(path.kind, Path)
  assert_eq(path.span, { start: 11, end: 17, line: 2, column: 3, })
  assert_eq(lexer.peek(), path)
  assert_eq(lexer.next(), path)
  let punctuation = lexer.next()
  assert_eq(punctuation.kind, Semicolon)
  assert_eq(punctuation.span, { start: 17, end: 18, line: 2, column: 8, })
  let keyword = lexer.next()
  assert_eq(keyword.kind, Qreg)
  assert_eq(keyword.span, { start: 20, end: 24, line: 3, column: 1, })
  let eof = lexer.next()
  assert_eq(eof.kind, Eof)
  assert_eq(eof.span, { start: 30, end: 30, line: 3, column: 11, })
  assert_eq(lexer.next(), eof)
}

///|
test "malformed tokens report their starting location" {
  for
    source in [
      "=", "03", ".", "1.2e+", "2e3", "1.2.3", "CXfoo", "_q", "'a'", "\"a", "\"a\nb\"",
    ] {
    let lexer = Lexer::new("// comment\r\n  " + source)
    let result = Ok(lexer.next()) catch { error => Err(error) }
    assert_true(result is Err(Lex(message=_, line=2, column=3)), msg=source)
  }
}
