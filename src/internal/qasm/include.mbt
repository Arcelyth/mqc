///|
/// Search the caller's directories in order. An include must be relative
/// and cannot use parent directories to leave the search path.
pub fn read_include(include_path : ArrayView[String], name : String) -> String? {
  let relative = @path.Path(name).normalize()
  let path = relative.to_string()
  if relative.is_absolute() ||
    path == ".." ||
    path.has_prefix("../") ||
    path.has_prefix("..\\") ||
    name.contains("\u0000") {
    return None
  }
  for dir in include_path {
    let file = (@path.Path(dir) / relative).to_string()
    if (@fs.is_file(file) catch { _ => false }) {
      return Some(@fs.read_file_to_string(file)) catch { _ => None }
    }
  }
  None
}
