//// Redis formula. Defaults to `redis:7-alpine` with no auth.
////
////     use cache <- testcontainer.with_formula(
////       redis.new() |> redis.formula(),
////     )
////
////     // cache.url, cache.host, cache.port

import cowl
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/uri

import testcontainer/container
import testcontainer/formula
import testcontainer/network
import testcontainer/port
import testcontainer/wait
import testcontainer_formulas/internal/network_address
import testcontainer_formulas/internal/readiness

/// Typed output handed to the body of `testcontainer.with_formula/2`.
pub type RedisContainer {
  RedisContainer(
    container: container.Container,
    url: String,
    host: String,
    port: Int,
    password: Option(cowl.Secret(String)),
    /// URL for other containers on the same network. `None` unless the
    /// container has both a network and a name.
    network_url: Option(String),
  )
}

/// Redis-specific configuration. Build with `new/0` + `with_*`.
pub opaque type RedisConfig {
  RedisConfig(
    image: String,
    password: Option(cowl.Secret(String)),
    extra_wait: Option(wait.WaitStrategy),
    network: Option(String),
    name: Option(String),
    customise: fn(container.ContainerSpec) -> container.ContainerSpec,
  )
}

/// Sensible default: `redis:7-alpine`, no auth, no persistence.
pub fn new() -> RedisConfig {
  RedisConfig(
    image: "redis:7-alpine",
    password: None,
    extra_wait: None,
    network: None,
    name: None,
    customise: fn(spec) { spec },
  )
}

/// Replaces the image entirely.
pub fn with_image(c: RedisConfig, image: String) -> RedisConfig {
  RedisConfig(..c, image: image)
}

/// Shorthand for `redis:<version>`.
pub fn with_version(c: RedisConfig, version: String) -> RedisConfig {
  RedisConfig(..c, image: "redis:" <> version)
}

/// Enables Redis auth by starting `redis-server --requirepass <password>`.
pub fn with_password(c: RedisConfig, pass: String) -> RedisConfig {
  RedisConfig(..c, password: Some(cowl.secret(pass)))
}

/// Same as `with_password/2` when the value is already a `cowl.Secret`.
pub fn with_secret_password(
  c: RedisConfig,
  pass: cowl.Secret(String),
) -> RedisConfig {
  RedisConfig(..c, password: Some(pass))
}

/// Disables Redis auth (default behaviour).
pub fn without_password(c: RedisConfig) -> RedisConfig {
  RedisConfig(..c, password: None)
}

/// Adds an extra wait strategy on top of the default
/// `log("Ready to accept connections")`.
pub fn with_extra_wait(c: RedisConfig, s: wait.WaitStrategy) -> RedisConfig {
  RedisConfig(..c, extra_wait: Some(s))
}

pub fn on_network(c: RedisConfig, net: network.Network) -> RedisConfig {
  RedisConfig(..c, network: Some(network.name(net)))
}

/// Same as `on_network/2` when you already have the Docker network name.
pub fn on_network_name(c: RedisConfig, net: String) -> RedisConfig {
  RedisConfig(..c, network: Some(net))
}

pub fn with_name(c: RedisConfig, n: String) -> RedisConfig {
  RedisConfig(..c, name: Some(n))
}

/// Customises the container with any `testcontainer/container` builder, such as
/// `with_env` or `with_readonly_bind`. Runs after the formula has configured
/// it, so `wait_for` replaces the default readiness check. Repeated calls all
/// apply, in order.
pub fn with_spec(
  c: RedisConfig,
  customise: fn(container.ContainerSpec) -> container.ContainerSpec,
) -> RedisConfig {
  RedisConfig(..c, customise: fn(spec) { customise(c.customise(spec)) })
}

/// Builds the `Formula(RedisContainer)` ready to pass to
/// `testcontainer.with_formula/2`.
pub fn formula(c: RedisConfig) -> formula.Formula(RedisContainer) {
  let redis_port = port.tcp(6379)
  let base_wait = wait.log("Ready to accept connections")

  let with_basic =
    container.new(c.image)
    |> container.expose_port(redis_port)
    |> container.wait_for(readiness.combine(base_wait, c.extra_wait))

  let with_auth = case c.password {
    None -> with_basic
    Some(secret) -> {
      use pass <- cowl.with_secret(secret)
      with_basic
      |> container.with_command(["redis-server", "--requirepass", pass])
    }
  }

  let with_net = case c.network {
    None -> with_auth
    Some(n) -> with_auth |> container.on_network(n)
  }

  let final_spec = case c.name {
    None -> with_net
    Some(n) -> with_net |> container.with_name(n)
  }

  let spec = c.customise(final_spec)
  let url = fn(host, port) {
    let credentials = case c.password {
      None -> ""
      Some(pass) -> ":" <> cowl.with_secret(pass, uri.percent_encode) <> "@"
    }
    "redis://" <> credentials <> host <> ":" <> int.to_string(port)
  }

  formula.new(spec, fn(running) {
    use mapped_port <- result.try(container.host_port(running, redis_port))
    let host = container.host(running)
    Ok(RedisContainer(
      container: running,
      url: url(host, mapped_port),
      host: host,
      port: mapped_port,
      password: c.password,
      network_url: network_address.url(spec, url(_, 6379)),
    ))
  })
}
