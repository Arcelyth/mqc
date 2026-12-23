///|
#derive(Eq, Hash)
priv struct SymbolId(Int32)

///|
priv enum Symbol {
  Decl(Binding)
  Const(EvalValue)
  Input(EvalValue)
  Formal(@builder.GateFormal)
  Index(() -> Int32, @semantic.Type)
}

///|
priv enum ScopeKind {
  Global
  Block
  Loop
  Definition
}

///|
priv struct Scope {
  kind : ScopeKind
  names : Map[String, SymbolId]
  parent : Scope?
}

///|
priv struct SymbolTable {
  mut scope : Scope
  entries : Map[SymbolId, Symbol]
  mut next_id : Int32
}

///|
fn SymbolTable::new() -> SymbolTable {
  let table : SymbolTable = {
    scope: { kind: Global, names: {}, parent: None, },
    entries: {},
    next_id: 0,
  }
  for (name, gate) in @builder.builtin_gates {
    table.insert(name, Decl(Gate(gate)))
  }
  table
}

///|
fn SymbolTable::enter(self : SymbolTable, kind : ScopeKind) -> Unit {
  self.scope = { kind, names: {}, parent: Some(self.scope), }
}

///|
fn SymbolTable::leave(self : SymbolTable) -> Unit {
  for id in self.scope.names.values() {
    self.entries.remove(id)
  }
  self.scope = self.scope.parent.unwrap()
}

///|
fn SymbolTable::insert(
  self : SymbolTable,
  name : String,
  symbol : Symbol,
) -> Unit {
  let id = SymbolId(self.next_id)
  self.next_id += 1
  self.scope.names[name] = id
  self.entries[id] = symbol
}

///|
fn SymbolTable::bind(
  self : SymbolTable,
  name : Spanned[StringView],
  symbol : Symbol,
) -> Unit raise @builder.BuildError {
  let key = name.value.to_owned()
  if self.scope.names.contains(key) ||
    @builder.math_constant(name.value) is Some(_) {
    raise name.span.build_error("'\{key}' is already declared")
  }
  self.insert(key, symbol)
}

///|
fn SymbolTable::resolve(self : SymbolTable, name : String) -> Symbol? {
  let mut definition = false
  for scope = self.scope {
    if scope.names.get(name) is Some(id) {
      let symbol = self.entries[id]
      if definition && !(symbol is (Const(_) | Decl(Gate(_)))) {
        return None
      }
      return Some(symbol)
    }
    if scope.kind is Definition {
      definition = true
    }
    guard scope.parent is Some(parent) else { return None }
    continue parent
  }
}

///|
fn Scope::in_loop(self : Scope) -> Bool {
  for scope = self {
    match scope.kind {
      Loop => return true
      Block => continue scope.parent.unwrap()
      Global | Definition => return false
    }
  }
}
