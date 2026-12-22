//// MariaDB formula. Defaults to `mariadb:12.3` with app credentials.
////
////     use db <- testcontainer.with_formula(
////       mariadb.new()
////       |> mariadb.with_database("app_test")
////       |> mariadb.with_username("app")
////       |> mariadb.with_password("secret")
////       |> mariadb.formula(),
////     )
////
////     // db.connection_url, db.host, db.port, db.database, db.username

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
pub type MariadbContainer {
  MariadbContainer(
    container: container.Container,
    /// Uses the `mysql://` scheme, the one most drivers accept.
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

/// MariaDB-specific configuration. Build with `new/0` + `with_*`.
pub opaque type MariadbConfig {
  MariadbConfig(
    image: String,
    database: String,
    username: String,
    password: cowl.Secret(String),
    root_password: cowl.Secret(String),
    extra_wait: Option(wait.WaitStrategy),
    network: Option(String),
    name: Option(String),
    customise: fn(container.ContainerSpec) -> container.ContainerSpec,
  )
}

/// Sensible defaults: `mariadb:12.3` / `app` / `app` / `root`.
pub fn new() -> MariadbConfig {
  MariadbConfig(
    image: "mariadb:12.3",
    database: "app",
    username: "app",
    password: cowl.secret("app"),
    root_password: cowl.secret("root"),
    extra_wait: None,
    network: None,
    name: None,
    customise: fn(spec) { spec },
  )
}

/// Replaces the image entirely.
pub fn with_image(c: MariadbConfig, image: String) -> MariadbConfig {
  MariadbConfig(..c, image: image)
}

/// Shorthand: keep `mariadb:` prefix, override only the tag.
pub fn with_version(c: MariadbConfig, version: String) -> MariadbConfig {
  MariadbConfig(..c, image: "mariadb:" <> version)
}

pub fn with_database(c: MariadbConfig, db: String) -> MariadbConfig {
  MariadbConfig(..c, database: db)
}

/// Sets the user of the returned `connection_url`, created at startup. With
/// `"root"` no extra user is created: `with_password/2` sets the root password
/// and `with_root_password/2` is ignored.
pub fn with_username(c: MariadbConfig, user: String) -> MariadbConfig {
  MariadbConfig(..c, username: user)
}

pub fn with_password(c: MariadbConfig, pass: String) -> MariadbConfig {
  MariadbConfig(..c, password: cowl.secret(pass))
}

pub fn with_secret_password(
  c: MariadbConfig,
  pass: cowl.Secret(String),
) -> MariadbConfig {
  MariadbConfig(..c, password: pass)
}

/// Root password used by the MariaDB image bootstrap.
pub fn with_root_password(c: MariadbConfig, pass: String) -> MariadbConfig {
  MariadbConfig(..c, root_password: cowl.secret(pass))
}

/// Same as `with_root_password/2` when the value is already a `cowl.Secret`.
pub fn with_secret_root_password(
  c: MariadbConfig,
  pass: cowl.Secret(String),
) -> MariadbConfig {
  MariadbConfig(..c, root_password: pass)
}

/// Adds an extra wait strategy on top of the default, which runs the
/// `healthcheck.sh` script of the official image.
pub fn with_extra_wait(
  c: MariadbConfig,
  s: wait.WaitStrategy,
) -> MariadbConfig {
  MariadbConfig(..c, extra_wait: Some(s))
}

pub fn on_network(c: MariadbConfig, net: network.Network) -> MariadbConfig {
  MariadbConfig(..c, network: Some(network.name(net)))
}

/// Same as `on_network/2` when you already have the Docker network name.
pub fn on_network_name(c: MariadbConfig, net: String) -> MariadbConfig {
  MariadbConfig(..c, network: Some(net))
}

pub fn with_name(c: MariadbConfig, n: String) -> MariadbConfig {
  MariadbConfig(..c, name: Some(n))
}

/// Customises the container with any `testcontainer/container` builder, such as
/// `with_env` or `with_readonly_bind`. Runs after the formula has configured
/// it, so `wait_for` replaces the default readiness check. Repeated calls all
/// apply, in order.
pub fn with_spec(
  c: MariadbConfig,
  customise: fn(container.ContainerSpec) -> container.ContainerSpec,
) -> MariadbConfig {
  MariadbConfig(..c, customise: fn(spec) { customise(c.customise(spec)) })
}

/// Builds the `Formula(MariadbContainer)` ready to pass to
/// `testcontainer.with_formula/2`.
pub fn formula(c: MariadbConfig) -> formula.Formula(MariadbContainer) {
  let mariadb_port = port.tcp(3306)
  // `--connect` rejects the temporary server that runs the init scripts,
  // because it has networking disabled.
  let base_wait =
    wait.command(["healthcheck.sh", "--connect", "--innodb_initialized"])

  let with_creds =
    container.new(c.image)
    |> container.expose_port(mariadb_port)
    |> container.with_env("MARIADB_DATABASE", c.database)
    |> container.wait_for(readiness.combine(base_wait, c.extra_wait))
    |> with_credentials(c)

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
    "mysql://"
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
    use mapped_port <- result.try(container.host_port(running, mariadb_port))
    let host = container.host(running)
    Ok(MariadbContainer(
      container: running,
      connection_url: url(host, mapped_port),
      host: host,
      port: mapped_port,
      database: c.database,
      username: c.username,
      password: c.password,
      network_url: network_address.url(spec, url(_, 3306)),
    ))
  })
}

// The image already creates root, so it must not be created again.
fn with_credentials(
  spec: container.ContainerSpec,
  c: MariadbConfig,
) -> container.ContainerSpec {
  case c.username {
    "root" ->
      spec |> container.with_secret_env("MARIADB_ROOT_PASSWORD", c.password)
    _ ->
      spec
      |> container.with_env("MARIADB_USER", c.username)
      |> container.with_secret_env("MARIADB_PASSWORD", c.password)
      |> container.with_secret_env("MARIADB_ROOT_PASSWORD", c.root_password)
  }
}
