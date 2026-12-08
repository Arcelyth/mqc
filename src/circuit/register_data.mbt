///|
#derive(Eq)
struct RegisterData[I] {
  entries : @vector.Vector[(String, ReadOnlyArray[I])]
}

///|
pub fn[I] RegisterData::new() -> RegisterData[I] {
  { entries: @vector.empty(), }
}

///|
pub fn[I] RegisterData::add(
  self : RegisterData[I],
  name : String,
  wires : ReadOnlyArray[I],
) -> RegisterData[I] {
  { entries: self.entries.push((name, wires)), }
}

///|
pub fn[I] RegisterData::iter(
  self : RegisterData[I],
) -> Iter[(String, ReadOnlyArray[I])] {
  self.entries.iter()
}

///|
/// Append declarations from other in order. Skip a declaration when its
/// name and ordered wires already appear in self.
pub fn[I : Eq + Hash] RegisterData::merge(
  self : RegisterData[I],
  other : RegisterData[I],
) -> RegisterData[I] {
  guard !self.entries.is_empty() else { return other }
  guard !other.entries.is_empty() else { return self }
  let existing = @hashset.from_iter(self.iter())
  let mut entries = self.entries
  for entry in other.iter() {
    if !existing.contains(entry) {
      entries = entries.push(entry)
    }
  }
  { entries, }
}

///|
fn[I, J] RegisterData::map_wires(
  self : RegisterData[I],
  map : (I) -> J,
) -> RegisterData[J] {
  let entries = self.entries.map(entry => {
    let (name, wires) = entry
    (name, wires.map(map))
  })
  { entries, }
}
