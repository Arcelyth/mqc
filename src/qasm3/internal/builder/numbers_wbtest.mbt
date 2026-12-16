///|
test "hardware ticks must be exact whole numbers in UInt64 range" {
  let span : SourceRange = { start: 0, end: 0, }
  assert_eq(duration_literal("2.5e2dt", span).duration(span), Dt(250UL))
  assert_eq(
    duration_literal("9007199254740993.0dt", span).duration(span),
    Dt(9007199254740993UL),
  )
  for text in ["1.5dt", "18446744073709551616dt", "1e999dt"] {
    let result = Ok(duration_literal(text, span)) catch { e => Err(e) }
    assert_true(result is Err(Invalid(_, _)))
  }
}
