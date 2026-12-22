import gleam/int
import gleam/option.{type Option, None, Some}

import testcontainer/wait

/// Requires both the formula's own wait and the user's extra one, if any.
/// `wait.all_of` ignores the timeouts of its inner strategies, so the longer
/// of the two is set on the combined strategy.
pub fn combine(
  base: wait.WaitStrategy,
  extra: Option(wait.WaitStrategy),
) -> wait.WaitStrategy {
  case extra {
    None -> base
    Some(extra) ->
      wait.all_of([base, extra])
      |> wait.with_timeout(int.max(
        wait.timeout_ms(base),
        wait.timeout_ms(extra),
      ))
  }
}
