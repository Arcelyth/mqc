///|
#derive(Eq)
priv enum Mode {
  /// Ordinary OpenQASM source.
  Normal
  /// The version number following `OPENQASM`.
  Version
  /// The quoted string following `include` or `defcalgrammar`.
  Quoted
  /// The rest of a pragma or annotation line.
  Line
  /// Whitespace and comments before the opening brace of a `cal`.
  Cal
  /// The restricted tokens before the opening brace of a `defcal`.
  Defcal
  /// Raw calibration text up to the matching outer brace.
  Body
}

///|
/// Check whether a character can start an OpenQASM identifier.
fn initial(c : Char) -> Bool {
  let n = c.to_int()
  if n < 128 {
    return c == '_' || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')
  }
  let mut lo = 0
  let mut hi = letters.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    let (a, b) = letters[mid]
    if n < a {
      hi = mid
    } else if n > b {
      lo = mid + 1
    } else {
      return true
    }
  }
  false
}

///|
/// Return the UTF-16 length of the identifier at the start of the view.
fn name_len(s : StringView) -> Int32 {
  let mut n = 0
  for c in s {
    if (n == 0 || c < '0' || c > '9') && !initial(c) {
      break
    }
    n += c.utf16_len()
  }
  n
}

///|
/// Return the UTF-16 length of the calibration body up to its outer closing brace.
fn body_len(s : StringView, pos : Int32) -> Int32 raise LexError {
  let mut depth = 0
  for i = 0; i < s.length(); i = i + 1 {
    match s[i] {
      123 => depth += 1
      125 => if depth == 0 { return i } else { depth -= 1 }
      _ => ()
    }
  }
  raise Invalid(pos - 1, "unterminated calibration block")
}

///|
const DEC = re"[0-9](_?[0-9])*"

///|
const FLOATING = re"([0-9](_?[0-9])*[eE][+\-]?[0-9](_?[0-9])*|([0-9](_?[0-9])*\.[0-9](_?[0-9])*|[0-9](_?[0-9])*\.|\.[0-9](_?[0-9])*)([eE][+\-]?[0-9](_?[0-9])*)?)"

///|
/// Read a numeric literal, including timing and imaginary suffixes in normal source.
fn number(s : StringView, header : Bool) -> (TokenKind, StringView) {
  if !header {
    lexmatch s with longest {
      (re"^" + (DEC | FLOATING) + re"[ \t]*im", after=r) =>
        return (ImaginaryLiteral, r)
      (re"^" + (DEC | FLOATING) + re"[ \t]*(dt|ns|us|µs|ms|s)", after=r) =>
        return (TimingLiteral, r)
      _ => ()
    }
  }
  lexmatch s with longest {
    (re"^0[bB][01](_?[01])*", after=r) => (BinaryIntegerLiteral, r)
    (re"^0o[0-7](_?[0-7])*", after=r) => (OctalIntegerLiteral, r)
    (re"^0[xX][a-fA-F0-9](_?[a-fA-F0-9])*", after=r) => (HexIntegerLiteral, r)
    (re"^" + FLOATING, after=r) => (FloatLiteral, r)
    (re"^" + DEC, after=r) => (DecimalIntegerLiteral, r)
    _ => (DOT, s[1:])
  }
}

///|
fn regular(
  s : StringView,
  pos : Int32,
  header : Bool,
) -> (TokenKind, StringView) raise LexError {
  let n = name_len(s)
  if n > 0 {
    let k = keyword(s[:n], header)
    return (k, s[n:])
  }
  if !header && s.has_prefix("@") {
    let len = name_len(s[1:])
    if len > 0 {
      return (AnnotationKeyword, s[1 + len:])
    }
  }
  lexmatch s with longest {
    (re"^\$[0-9]+", after=r) => (HardwareQubit, r)
    (re"^\u{22}[01](_?[01])*\u{22}", after=r) => (BitstringLiteral, r)
    (re"^[0-9.]", after=_) => {
      let result = number(s, header)
      if header && result.0 == DOT {
        raise Invalid(pos, "unexpected dot")
      }
      result
    }
    _ => if header { header_symbol(s, pos) } else { symbol(s, pos) }
  }
}

///|
pub fn lex(source : String) -> Array[Token] raise LexError {
  let out : Array[Token] = []
  let mut mode = Normal
  let mut s = source[:]
  while s.length() > 0 {
    let pos = source.length() - s.length()
    if mode == Body {
      let len = body_len(s, pos)
      if len > 0 {
        out.push({ kind: CalibrationBlock, start: pos, end: pos + len, })
      }
      out.push({ kind: RBRACE, start: pos + len, end: pos + len + 1, })
      s = s[len + 1:]
      mode = Normal
      continue
    }
    if mode == Line {
      lexmatch s with longest {
        (re"^[ \t]+", after=r) => s = r
        (re"^[\r\n]", after=r) => {
          s = r
          mode = Normal
        }
        (re"^[^ \t\r\n][^\r\n]*", after=r) => {
          out.push({
            kind: RemainingLineContent,
            start: pos,
            end: source.length() - r.length(),
          })
          s = r
        }
        _ => raise Invalid(pos, "invalid line")
      }
      continue
    }
    lexmatch s {
      (re"^[ \t\r\n]+", after=r) => {
        s = r
        continue
      }
      _ => ()
    }
    if mode == Version {
      lexmatch s with longest {
        (re"^[0-9]+(\.[0-9]+)?", after=r) => {
          out.push({
            kind: VersionSpecifier,
            start: pos,
            end: source.length() - r.length(),
          })
          s = r
          mode = Normal
          continue
        }
        _ => raise Invalid(pos, "expected version")
      }
    }
    if mode == Quoted {
      let rest = lexmatch s with longest {
        (re"^\u{22}[^\u{22}\r\t\n]+\u{22}", after=r) => r
        (re"^'[^'\r\t\n]+'", after=r) => r
        _ => raise Invalid(pos, "expected quoted string")
      }
      out.push({
        kind: StringLiteral,
        start: pos,
        end: source.length() - rest.length(),
      })
      s = rest
      mode = Normal
      continue
    }
    lexmatch s {
      (re"^//[^\r\n]*", after=r) => {
        s = r
        continue
      }
      (re"^/\*", after=r) => {
        guard r.find("*/") is Some(i) else {
          raise Invalid(pos, "unterminated comment")
        }
        s = r[i + 2:]
        continue
      }
      _ => ()
    }
    if (mode == Cal || mode == Defcal) && s.has_prefix("{") {
      out.push({ kind: LBRACE, start: pos, end: pos + 1, })
      s = s[1:]
      mode = Body
      continue
    }
    if mode == Cal {
      raise Invalid(pos, "expected opening brace after cal")
    }
    let (kind, rest) = regular(s, pos, mode == Defcal)
    out.push({ kind, start: pos, end: source.length() - rest.length(), })
    s = rest
    mode = match kind {
      INCLUDE | DEFCALGRAMMAR => Quoted
      OPENQASM => Version
      PRAGMA | AnnotationKeyword => Line
      CAL => Cal
      DEFCAL => Defcal
      _ => mode
    }
  }
  let n = source.length()
  match mode {
    Quoted => raise Invalid(n, "missing quoted string")
    Version => raise Invalid(n, "missing version")
    Cal | Defcal => raise Invalid(n, "missing calibration body")
    Body => raise Invalid(n - 1, "unterminated calibration block")
    _ => ()
  }
  out.push({ kind: Eof, start: n, end: n, })
  out
}
