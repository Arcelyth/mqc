///|
pub(all) struct SourceRange {
  start : Int32
  end : Int32
}

///|
pub(all) suberror BuildError {
  Invalid(SourceRange, String)
}

///|
struct Budget {
  mut remaining : Int32
}

///|
pub fn Budget::new(remaining : Int32) -> Budget {
  { remaining, }
}

///|
pub fn Budget::reserve(
  self : Budget,
  count : Int32,
  span : SourceRange,
) -> Unit raise BuildError {
  guard count <= self.remaining else {
    raise Invalid(span, "circuit expansion limit exceeded")
  }
  self.remaining -= count
}
