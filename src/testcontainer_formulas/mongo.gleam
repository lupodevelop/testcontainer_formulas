//// Mongo formula. Defaults to `mongo:7` with root auth.
////
////     use db <- testcontainer.with_formula(
////       mongo.new()
////       |> mongo.with_database("app_test")
////       |> mongo.with_username("app")
////       |> mongo.with_password("secret")
////       |> mongo.formula(),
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
pub type MongoContainer {
  MongoContainer(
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

/// Mongo-specific configuration. Build with `new/0` + `with_*`.
pub opaque type MongoConfig {
  MongoConfig(
    image: String,
    database: String,
    username: String,
    password: cowl.Secret(String),
    auth_database: String,
    extra_wait: Option(wait.WaitStrategy),
    network: Option(String),
    name: Option(String),
    customise: fn(container.ContainerSpec) -> container.ContainerSpec,
  )
}

/// Sensible defaults: `mongo:7` / db `app` / user `root` / pass `root`.
pub fn new() -> MongoConfig {
  MongoConfig(
    image: "mongo:7",
    database: "app",
    username: "root",
    password: cowl.secret("root"),
    auth_database: "admin",
    extra_wait: None,
    network: None,
    name: None,
    customise: fn(spec) { spec },
  )
}

/// Replaces the image entirely.
pub fn with_image(c: MongoConfig, image: String) -> MongoConfig {
  MongoConfig(..c, image: image)
}

/// Shorthand: keep `mongo:` prefix, override only the tag.
pub fn with_version(c: MongoConfig, version: String) -> MongoConfig {
  MongoConfig(..c, image: "mongo:" <> version)
}

/// Sets `MONGO_INITDB_DATABASE`. The image creates this database during
/// bootstrap, but `mongosh` will still connect through `auth_database`
/// (default `"admin"`).
pub fn with_database(c: MongoConfig, db: String) -> MongoConfig {
  MongoConfig(..c, database: db)
}

/// Sets `MONGO_INITDB_ROOT_USERNAME`. This is the **root** user the image
/// creates at startup, used by the returned `connection_url`.
pub fn with_username(c: MongoConfig, user: String) -> MongoConfig {
  MongoConfig(..c, username: user)
}

/// Sets `MONGO_INITDB_ROOT_PASSWORD` for the root user.
pub fn with_password(c: MongoConfig, pass: String) -> MongoConfig {
  MongoConfig(..c, password: cowl.secret(pass))
}

/// Same as `with_password/2` when the value is already a `cowl.Secret`.
pub fn with_secret_password(
  c: MongoConfig,
  pass: cowl.Secret(String),
) -> MongoConfig {
  MongoConfig(..c, password: pass)
}

/// Authentication database used in the returned Mongo URI.
pub fn with_auth_database(c: MongoConfig, db: String) -> MongoConfig {
  MongoConfig(..c, auth_database: db)
}

/// Adds an extra wait strategy on top of the default
/// `all_of([port(27017), log_times("Waiting for connections", 2)])`.
/// The `log_times(_, 2)` matches the second emission of that line, which
/// is the post-bootstrap restart with `--auth` enabled — earlier, clients
/// using `MONGO_INITDB_ROOT_USERNAME` race the auth-bootstrap and fail
/// with "Authentication failed". Stays image-agnostic (no dependency on
/// `mongosh` being present in the image).
pub fn with_extra_wait(c: MongoConfig, s: wait.WaitStrategy) -> MongoConfig {
  MongoConfig(..c, extra_wait: Some(s))
}

pub fn on_network(c: MongoConfig, net: network.Network) -> MongoConfig {
  MongoConfig(..c, network: Some(network.name(net)))
}

/// Same as `on_network/2` when you already have the Docker network name.
pub fn on_network_name(c: MongoConfig, net: String) -> MongoConfig {
  MongoConfig(..c, network: Some(net))
}

pub fn with_name(c: MongoConfig, n: String) -> MongoConfig {
  MongoConfig(..c, name: Some(n))
}

/// Customises the container with any `testcontainer/container` builder, such as
/// `with_env` or `with_readonly_bind`. Runs after the formula has configured
/// it, so `wait_for` replaces the default readiness check. Repeated calls all
/// apply, in order.
pub fn with_spec(
  c: MongoConfig,
  customise: fn(container.ContainerSpec) -> container.ContainerSpec,
) -> MongoConfig {
  MongoConfig(..c, customise: fn(spec) { customise(c.customise(spec)) })
}

/// Builds the `Formula(MongoContainer)` ready to pass to
/// `testcontainer.with_formula/2`.
pub fn formula(c: MongoConfig) -> formula.Formula(MongoContainer) {
  let mongo_port = port.tcp(27_017)
  // The mongo image entrypoint emits "Waiting for connections" twice when
  // root creds are configured: once during the no-auth bootstrap pass, then
  // again after restart with `--auth` enabled. Matching the second occurrence
  // avoids racing the auth-restart with "Authentication failed".
  let base_wait =
    wait.all_of([
      wait.port(27_017),
      wait.log_times("Waiting for connections", 2),
    ])

  let with_auth =
    container.new(c.image)
    |> container.expose_port(mongo_port)
    |> container.with_env("MONGO_INITDB_DATABASE", c.database)
    |> container.with_env("MONGO_INITDB_ROOT_USERNAME", c.username)
    |> container.with_secret_env("MONGO_INITDB_ROOT_PASSWORD", c.password)
    |> container.wait_for(readiness.combine(base_wait, c.extra_wait))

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
    use pass <- cowl.with_secret(c.password)
    "mongodb://"
    <> uri.percent_encode(c.username)
    <> ":"
    <> uri.percent_encode(pass)
    <> "@"
    <> host
    <> ":"
    <> int.to_string(port)
    <> "/"
    <> uri.percent_encode(c.database)
    <> "?authSource="
    <> uri.percent_encode(c.auth_database)
  }

  formula.new(spec, fn(running) {
    use mapped_port <- result.try(container.host_port(running, mongo_port))
    let host = container.host(running)
    Ok(MongoContainer(
      container: running,
      connection_url: url(host, mapped_port),
      host: host,
      port: mapped_port,
      database: c.database,
      username: c.username,
      password: c.password,
      network_url: network_address.url(spec, url(_, 27_017)),
    ))
  })
}
