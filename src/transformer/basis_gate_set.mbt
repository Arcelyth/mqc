///|
pub(open) trait BasisGate {
  fn name(Self) -> String
}

///|
pub impl BasisGate for String with fn name(self) {
  self
}

///|
pub impl BasisGate for @gate.StandardGate with fn name(self) {
  @gate.StandardGate::name(self)
}

///|
pub impl BasisGate for @gate.Gate with fn name(self) {
  @gate.Gate::name(self)
}

///|
/// A set of gate names.
struct BasisGateSet {
  names : @hashset.HashSet[String]
}

///|
pub fn BasisGateSet::new() -> BasisGateSet {
  { names: @hashset.empty(), }
}

///|
/// Return a basis that also includes this gate.
pub fn[B : BasisGate] BasisGateSet::add(
  self : BasisGateSet,
  gate : B,
) -> BasisGateSet {
  { names: self.names.insert(gate.name()), }
}

///|
/// Check whether the basis includes this gate by name.
pub fn[B : BasisGate] BasisGateSet::contains(
  self : BasisGateSet,
  gate : B,
) -> Bool {
  self.names.contains(gate.name())
}
