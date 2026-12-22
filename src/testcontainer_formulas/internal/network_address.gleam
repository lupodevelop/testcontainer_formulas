import gleam/option.{type Option, None, Some}

import testcontainer/container

/// Builds a URL from the container's name, which other containers on the same
/// network can resolve. `None` unless both a network and a name are set.
pub fn url(
  spec: container.ContainerSpec,
  build: fn(String) -> String,
) -> Option(String) {
  case container.network(spec), container.name(spec) {
    Some(_), Some(name) -> Some(build(name))
    _, _ -> None
  }
}
