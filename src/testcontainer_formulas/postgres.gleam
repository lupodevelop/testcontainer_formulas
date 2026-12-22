//// Postgres formula. Defaults to `postgres:16-alpine`, database `postgres`,
//// user `postgres`, password `postgres`.
////
////     use pg <- testcontainer.with_formula(
////       postgres.new()
////       |> postgres.with_database("myapp_test")
////       |> postgres.with_password("secret")
////       |> postgres.formula(),
////     )
////
////     // pg.connection_url, pg.host, pg.port, pg.database, pg.username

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
pub type PostgresContainer {
  PostgresContainer(
    container: container.Container,
    connection_url: String,
    host: String,
    port: Int,
    database: String,
    username: String,
    password: cowl.Secret(String),
    /// URL for other containers on the same network. `None` unless the
    /// container has both a network and a name.
    network_url: Option(String),
  )
}

/// Postgres-specific configuration. Build with `new/0` + `with_*`.
pub opaque type PostgresConfig {
  PostgresConfig(
    image: String,
    database: String,
    username: String,
    password: cowl.Secret(String),
    extra_wait: Option(wait.WaitStrategy),
    network: Option(String),
    name: Option(String),
    customise: fn(container.ContainerSpec) -> container.ContainerSpec,
  )
}

/// Sensible defaults: `postgres:16-alpine` / `postgres` / `postgres` / `postgres`.
pub fn new() -> PostgresConfig {
  PostgresConfig(
    image: "postgres:16-alpine",
    database: "postgres",
    username: "postgres",
    password: cowl.secret("postgres"),
    extra_wait: None,
    network: None,
    name: None,
    customise: fn(spec) { spec },
  )
}

/// Replaces the image entirely (e.g. for hardened images or different bases).
pub fn with_image(c: PostgresConfig, image: String) -> PostgresConfig {
  PostgresConfig(..c, image: image)
}

/// Shorthand: keep `postgres:` prefix, override only the tag.
pub fn with_version(c: PostgresConfig, version: String) -> PostgresConfig {
  PostgresConfig(..c, image: "postgres:" <> version)
}

pub fn with_database(c: PostgresConfig, db: String) -> PostgresConfig {
  PostgresConfig(..c, database: db)
}

pub fn with_username(c: PostgresConfig, user: String) -> PostgresConfig {
  PostgresConfig(..c, username: user)
}

pub fn with_password(c: PostgresConfig, pass: String) -> PostgresConfig {
  PostgresConfig(..c, password: cowl.secret(pass))
}

pub fn with_secret_password(
  c: PostgresConfig,
  pass: cowl.Secret(String),
) -> PostgresConfig {
  PostgresConfig(..c, password: pass)
}

/// Adds an extra wait strategy on top of the default, which runs
/// `pg_isready` over TCP inside the container. The image must provide it.
pub fn with_extra_wait(
  c: PostgresConfig,
  s: wait.WaitStrategy,
) -> PostgresConfig {
  PostgresConfig(..c, extra_wait: Some(s))
}

/// Attaches the container to the given network (typically built by
/// `testcontainer.with_network/2` or `testcontainer.with_stack/2`).
pub fn on_network(c: PostgresConfig, net: network.Network) -> PostgresConfig {
  PostgresConfig(..c, network: Some(network.name(net)))
}

/// Same as `on_network/2` when you already have the Docker network name.
pub fn on_network_name(c: PostgresConfig, net: String) -> PostgresConfig {
  PostgresConfig(..c, network: Some(net))
}

/// Names the container so other containers on the same network can reach
/// it (e.g. `"db"` → `db:5432`).
pub fn with_name(c: PostgresConfig, n: String) -> PostgresConfig {
  PostgresConfig(..c, name: Some(n))
}

/// Customises the container with any `testcontainer/container` builder, such as
/// `with_env` or `with_readonly_bind`. Runs after the formula has configured
/// it, so `wait_for` replaces the default readiness check. Repeated calls all
/// apply, in order.
pub fn with_spec(
  c: PostgresConfig,
  customise: fn(container.ContainerSpec) -> container.ContainerSpec,
) -> PostgresConfig {
  PostgresConfig(..c, customise: fn(spec) { customise(c.customise(spec)) })
}

/// Builds the `Formula(PostgresContainer)` ready to pass to
/// `testcontainer.with_formula/2`.
pub fn formula(c: PostgresConfig) -> formula.Formula(PostgresContainer) {
  let pg_port = port.tcp(5432)
  // The image first runs a temporary server, reachable only through the Unix
  // socket, to execute the init scripts. Probing over TCP skips it and
  // succeeds only once the final server is up.
  let base_wait = wait.command(["pg_isready", "-h", "127.0.0.1", "-p", "5432"])

  let with_creds =
    container.new(c.image)
    |> container.expose_port(pg_port)
    |> container.with_env("POSTGRES_DB", c.database)
    |> container.with_env("POSTGRES_USER", c.username)
    |> container.with_secret_env("POSTGRES_PASSWORD", c.password)
    |> container.wait_for(readiness.combine(base_wait, c.extra_wait))

  let with_net = case c.network {
    None -> with_creds
    Some(n) -> with_creds |> container.on_network(n)
  }

  let final_spec = case c.name {
    None -> with_net
    Some(n) -> with_net |> container.with_name(n)
  }

  let spec = c.customise(final_spec)
  let url = fn(host, port) {
    use pass <- cowl.with_secret(c.password)
    "postgresql://"
    <> uri.percent_encode(c.username)
    <> ":"
    <> uri.percent_encode(pass)
    <> "@"
    <> host
    <> ":"
    <> int.to_string(port)
    <> "/"
    <> uri.percent_encode(c.database)
  }

  formula.new(spec, fn(running) {
    use mapped_port <- result.try(container.host_port(running, pg_port))
    let host = container.host(running)
    Ok(PostgresContainer(
      container: running,
      connection_url: url(host, mapped_port),
      host: host,
      port: mapped_port,
      database: c.database,
      username: c.username,
      password: c.password,
      network_url: network_address.url(spec, url(_, 5432)),
    ))
  })
}
