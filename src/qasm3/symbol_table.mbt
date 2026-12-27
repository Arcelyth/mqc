///|
#derive(Eq, Hash)
priv struct SymbolId(Int32)

///|
priv enum Symbol {
  Decl(Binding)
  Const(EvalValue)
  Input(EvalValue)
  ArrayData(@semantic.Type, @semantic.ArrayRef, Register?)
  Local(@semantic.Type, Ref[EvalValue?])
  // Represents a variable whose type is known but whose value is unknown during semantic analysis
  Typed(@semantic.Type)
  Routine(Subroutine, Array[@semantic.Type], @semantic.Type, Int32)
  Formal(@builder.GateFormal)
  Index(EvalValue, () -> Unit)
}

///|
priv enum ScopeKind {
  Global
  Block
  Loop
  Definition
  Call(Int32)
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
  // Tracks array writes to detect mutations inside runtime-dependent control flow.
  mut array_writes : Int32
}

///|
fn SymbolTable::new() -> SymbolTable {
  let table : SymbolTable = {
    scope: { kind: Global, names: {}, parent: None, },
    entries: {},
    next_id: 0,
    array_writes: 0,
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
fn SymbolTable::base_symbol(
  self : SymbolTable,
  expr : Spanned[Expr],
) -> Symbol? {
  for e = expr {
    match e.value {
      Group(inner) | Index(inner, _) => continue inner
      Identifier(name) => return self.resolve(name.to_owned())
      _ => return None
    }
  }
}

///|
fn SymbolTable::resolve(self : SymbolTable, name : String) -> Symbol? {
  let mut before = None
  for scope = self.scope {
    // Definitions only see globals declared before them. Skip caller locals.
    if before is Some(limit) {
      guard scope.kind is Global else { continue scope.parent.unwrap() }
      guard scope.names.get(name) is Some(id) && id.0 < limit else {
        return None
      }
      let symbol = self.entries[id]
      return match symbol {
        Const(_) | Decl(Gate(_)) | Routine(_, _, _, _) => Some(symbol)
        _ => None
      }
    }
    if scope.names.get(name) is Some(id) {
      return Some(self.entries[id])
    }
    match scope.kind {
      Call(limit) => before = Some(limit)
      Definition => before = Some(self.next_id)
      Global => return None
      Block | Loop => ()
    }
    continue scope.parent.unwrap()
  }
}

///|
fn Scope::call_depth(self : Scope) -> Int32 {
  let mut depth = 0
  for scope = self {
    if scope.kind is Call(_) {
      depth += 1
    }
    guard scope.parent is Some(parent) else { return depth }
    continue parent
  }
}

///|
fn Scope::in_loop(self : Scope) -> Bool {
  for scope = self {
    match scope.kind {
      Loop => return true
      Block => continue scope.parent.unwrap()
      Global | Definition | Call(_) => return false
    }
  }
}

///|
fn SymbolTable::resolve_local(
  self : SymbolTable,
  name : Spanned[StringView],
) -> (@semantic.Type, Ref[EvalValue?]) raise BuildError {
  guard self.resolve(name.value.to_owned()) is Some(Local(ty, cell)) else {
    raise name.span.build_error(
      "'\{name.value}' is not a mutable local variable",
    )
  }
  (ty, cell)
}

///|
fn SymbolTable::check_writes(
  self : SymbolTable,
  before : Int32,
  span : Span,
) -> Unit raise BuildError {
  guard self.array_writes == before else {
    raise span.build_error("array writes cannot depend on runtime control flow")
  }
}
