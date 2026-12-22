//// MySQL formula. Defaults to `mysql:8.4` with app credentials.
////
////     use db <- testcontainer.with_formula(
////       mysql.new()
////       |> mysql.with_database("app_test")
////       |> mysql.with_username("app")
////       |> mysql.with_password("secret")
////       |> mysql.formula(),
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
pub type MysqlContainer {
  MysqlContainer(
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

/// MySQL-specific configuration. Build with `new/0` + `with_*`.
pub opaque type MysqlConfig {
  MysqlConfig(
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

/// Sensible defaults: `mysql:8.4` / `app` / `app` / `root`.
pub fn new() -> MysqlConfig {
  MysqlConfig(
    image: "mysql:8.4",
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
pub fn with_image(c: MysqlConfig, image: String) -> MysqlConfig {
  MysqlConfig(..c, image: image)
}

/// Shorthand: keep `mysql:` prefix, override only the tag.
pub fn with_version(c: MysqlConfig, version: String) -> MysqlConfig {
  MysqlConfig(..c, image: "mysql:" <> version)
}

pub fn with_database(c: MysqlConfig, db: String) -> MysqlConfig {
  MysqlConfig(..c, database: db)
}

/// Sets the user of the returned `connection_url`, created at startup. With
/// `"root"` no extra user is created: `with_password/2` sets the root password
/// and `with_root_password/2` is ignored.
pub fn with_username(c: MysqlConfig, user: String) -> MysqlConfig {
  MysqlConfig(..c, username: user)
}

pub fn with_password(c: MysqlConfig, pass: String) -> MysqlConfig {
  MysqlConfig(..c, password: cowl.secret(pass))
}

pub fn with_secret_password(
  c: MysqlConfig,
  pass: cowl.Secret(String),
) -> MysqlConfig {
  MysqlConfig(..c, password: pass)
}

/// Root password used by the MySQL image bootstrap.
pub fn with_root_password(c: MysqlConfig, pass: String) -> MysqlConfig {
  MysqlConfig(..c, root_password: cowl.secret(pass))
}

/// Same as `with_root_password/2` when the value is already a `cowl.Secret`.
pub fn with_secret_root_password(
  c: MysqlConfig,
  pass: cowl.Secret(String),
) -> MysqlConfig {
  MysqlConfig(..c, root_password: pass)
}

/// Adds an extra wait strategy on top of the default
/// `log_times("MY-010931", 2)`. `MY-010931` is the mysqld "Server ready"
/// message id, emitted once by the temporary bootstrap server and again
/// by the final TCP server — matching the second occurrence guarantees
/// `MYSQL_USER` exists and the server is reachable on port 3306.
pub fn with_extra_wait(c: MysqlConfig, s: wait.WaitStrategy) -> MysqlConfig {
  MysqlConfig(..c, extra_wait: Some(s))
}

pub fn on_network(c: MysqlConfig, net: network.Network) -> MysqlConfig {
  MysqlConfig(..c, network: Some(network.name(net)))
}

/// Same as `on_network/2` when you already have the Docker network name.
pub fn on_network_name(c: MysqlConfig, net: String) -> MysqlConfig {
  MysqlConfig(..c, network: Some(net))
}

pub fn with_name(c: MysqlConfig, n: String) -> MysqlConfig {
  MysqlConfig(..c, name: Some(n))
}

/// Customises the container with any `testcontainer/container` builder, such as
/// `with_env` or `with_readonly_bind`. Runs after the formula has configured
/// it, so `wait_for` replaces the default readiness check. Repeated calls all
/// apply, in order.
pub fn with_spec(
  c: MysqlConfig,
  customise: fn(container.ContainerSpec) -> container.ContainerSpec,
) -> MysqlConfig {
  MysqlConfig(..c, customise: fn(spec) { customise(c.customise(spec)) })
}

/// Builds the `Formula(MysqlContainer)` ready to pass to
/// `testcontainer.with_formula/2`.
pub fn formula(c: MysqlConfig) -> formula.Formula(MysqlContainer) {
  let mysql_port = port.tcp(3306)
  // The mysql image entrypoint starts a temporary server (socket-only,
  // port 0) to run init scripts, shuts it down, then starts the final
  // TCP-listening server. Both X Plugin and mysqld log "ready for
  // connections", so naive log-matching either fires too early or counts
  // X Plugin lines. `MY-010931` is the mysqld-specific message id for
  // "Server ready"; it occurs exactly twice (temp + final), so the
  // second occurrence is the final TCP-ready phase, after init scripts
  // have created `MYSQL_USER`.
  let base_wait = wait.log_times("MY-010931", 2)

  let with_creds =
    container.new(c.image)
    |> container.expose_port(mysql_port)
    |> container.with_env("MYSQL_DATABASE", c.database)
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
    use mapped_port <- result.try(container.host_port(running, mysql_port))
    let host = container.host(running)
    Ok(MysqlContainer(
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

// The image refuses to start when MYSQL_USER is "root".
fn with_credentials(
  spec: container.ContainerSpec,
  c: MysqlConfig,
) -> container.ContainerSpec {
  case c.username {
    "root" ->
      spec |> container.with_secret_env("MYSQL_ROOT_PASSWORD", c.password)
    _ ->
      spec
      |> container.with_env("MYSQL_USER", c.username)
      |> container.with_secret_env("MYSQL_PASSWORD", c.password)
      |> container.with_secret_env("MYSQL_ROOT_PASSWORD", c.root_password)
  }
}
