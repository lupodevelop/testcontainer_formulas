import cowl
import gleam/dict
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleeunit
import gleeunit/should

import testcontainer/container
import testcontainer/formula
import testcontainer/wait

import formula_contract
import testcontainer_formulas/mariadb
import testcontainer_formulas/mongo
import testcontainer_formulas/mysql
import testcontainer_formulas/postgres
import testcontainer_formulas/rabbitmq
import testcontainer_formulas/redis

pub fn main() -> Nil {
  gleeunit.main()
}

// Constructors don't crash and the builders return the expected opaque type.
pub fn postgres_builder_smoke_test() {
  formula_contract.run_builder_contract(fn() {
    postgres.new()
    |> postgres.with_version("15-alpine")
    |> postgres.with_database("myapp")
    |> postgres.with_username("app")
    |> postgres.with_password("hunter2")
    |> postgres.on_network_name("test-net")
    |> postgres.with_name("db")
    |> postgres.formula()
  })
}

pub fn redis_builder_smoke_test() {
  formula_contract.run_builder_contract(fn() {
    redis.new()
    |> redis.with_version("7-alpine")
    |> redis.on_network_name("test-net")
    |> redis.with_name("cache")
    |> redis.formula()
  })
}

pub fn redis_builder_with_password_smoke_test() {
  formula_contract.run_builder_contract(fn() {
    redis.new()
    |> redis.with_password("hunter2")
    |> redis.without_password()
    |> redis.with_secret_password(cowl.secret("hunter2"))
    |> redis.formula()
  })
}

pub fn mysql_builder_smoke_test() {
  formula_contract.run_builder_contract(fn() {
    mysql.new()
    |> mysql.with_version("8.4")
    |> mysql.with_database("myapp")
    |> mysql.with_username("app")
    |> mysql.with_password("hunter2")
    |> mysql.with_root_password("root-secret")
    |> mysql.on_network_name("test-net")
    |> mysql.with_name("db")
    |> mysql.formula()
  })
}

pub fn rabbitmq_builder_smoke_test() {
  formula_contract.run_builder_contract(fn() {
    rabbitmq.new()
    |> rabbitmq.with_version("3.13-management")
    |> rabbitmq.with_username("app")
    |> rabbitmq.with_password("hunter2")
    |> rabbitmq.with_vhost("/")
    |> rabbitmq.on_network_name("test-net")
    |> rabbitmq.with_name("mq")
    |> rabbitmq.formula()
  })
}

pub fn mongo_builder_smoke_test() {
  formula_contract.run_builder_contract(fn() {
    mongo.new()
    |> mongo.with_version("7")
    |> mongo.with_database("myapp")
    |> mongo.with_username("app")
    |> mongo.with_password("hunter2")
    |> mongo.with_auth_database("admin")
    |> mongo.on_network_name("test-net")
    |> mongo.with_name("mongo")
    |> mongo.formula()
  })
}

// Password value must never appear in `string.inspect` of the config -
// cowl.Secret is responsible for redaction.
pub fn postgres_password_not_in_inspect_test() {
  let cfg = postgres.new() |> postgres.with_password("supersecret-leak-canary")
  let inspected = string.inspect(cfg)
  string.contains(inspected, "supersecret-leak-canary") |> should.be_false()
}

pub fn redis_password_not_in_inspect_test() {
  let cfg = redis.new() |> redis.with_password("supersecret-leak-canary")
  let inspected = string.inspect(cfg)
  string.contains(inspected, "supersecret-leak-canary") |> should.be_false()
}

pub fn mysql_password_not_in_inspect_test() {
  let cfg = mysql.new() |> mysql.with_password("supersecret-leak-canary")
  let inspected = string.inspect(cfg)
  string.contains(inspected, "supersecret-leak-canary") |> should.be_false()
}

pub fn rabbitmq_password_not_in_inspect_test() {
  let cfg = rabbitmq.new() |> rabbitmq.with_password("supersecret-leak-canary")
  let inspected = string.inspect(cfg)
  string.contains(inspected, "supersecret-leak-canary") |> should.be_false()
}

pub fn mongo_password_not_in_inspect_test() {
  let cfg = mongo.new() |> mongo.with_password("supersecret-leak-canary")
  let inspected = string.inspect(cfg)
  string.contains(inspected, "supersecret-leak-canary") |> should.be_false()
}

// ---------------------------------------------------------------------------
// URL encoding: special characters in credentials and path segments must be
// percent-encoded. Built using the @internal `formula.extract/2` against a
// synthetic running Container - no Docker needed.
// ---------------------------------------------------------------------------

fn synthetic_container(
  port_pairs: List(#(#(Int, String), Int)),
) -> container.Container {
  container.build("id-x", "127.0.0.1", dict.from_list(port_pairs), False, 10)
}

pub fn postgres_connection_url_encodes_credentials_test() {
  let cont = synthetic_container([#(#(5432, "tcp"), 32_768)])
  let f =
    postgres.new()
    |> postgres.with_username("us:er")
    |> postgres.with_password("p@ss/word#1")
    |> postgres.with_database("my db?")
    |> postgres.formula()
  let assert Ok(pg) = formula.extract(f, cont)
  string.contains(pg.connection_url, "us%3Aer") |> should.be_true()
  string.contains(pg.connection_url, "p%40ss%2Fword%231") |> should.be_true()
  string.contains(pg.connection_url, "my%20db%3F") |> should.be_true()
  string.contains(pg.connection_url, "p@ss/word") |> should.be_false()
}

pub fn mysql_connection_url_encodes_credentials_test() {
  let cont = synthetic_container([#(#(3306, "tcp"), 32_769)])
  let f =
    mysql.new()
    |> mysql.with_username("us@er")
    |> mysql.with_password("p:ass/w#")
    |> mysql.with_database("db/1")
    |> mysql.formula()
  let assert Ok(db) = formula.extract(f, cont)
  string.contains(db.connection_url, "us%40er") |> should.be_true()
  string.contains(db.connection_url, "p%3Aass%2Fw%23") |> should.be_true()
  string.contains(db.connection_url, "db%2F1") |> should.be_true()
}

pub fn mongo_connection_url_encodes_credentials_and_auth_db_test() {
  let cont = synthetic_container([#(#(27_017, "tcp"), 32_770)])
  let f =
    mongo.new()
    |> mongo.with_username("ad min")
    |> mongo.with_password("p&w=q")
    |> mongo.with_database("db?1")
    |> mongo.with_auth_database("auth/db")
    |> mongo.formula()
  let assert Ok(m) = formula.extract(f, cont)
  string.contains(m.connection_url, "ad%20min") |> should.be_true()
  string.contains(m.connection_url, "p%26w%3Dq") |> should.be_true()
  string.contains(m.connection_url, "db%3F1") |> should.be_true()
  string.contains(m.connection_url, "authSource=auth%2Fdb") |> should.be_true()
}

pub fn rabbitmq_amqp_url_encodes_default_vhost_test() {
  let cont =
    synthetic_container([
      #(#(5672, "tcp"), 32_771),
      #(#(15_672, "tcp"), 32_772),
    ])
  let f = rabbitmq.new() |> rabbitmq.formula()
  let assert Ok(mq) = formula.extract(f, cont)
  // Default vhost "/" must be encoded as "%2F" per AMQP URL spec.
  string.contains(mq.amqp_url, "/%2F") |> should.be_true()
}

pub fn rabbitmq_amqp_url_encodes_custom_vhost_and_credentials_test() {
  let cont =
    synthetic_container([
      #(#(5672, "tcp"), 32_771),
      #(#(15_672, "tcp"), 32_772),
    ])
  let f =
    rabbitmq.new()
    |> rabbitmq.with_username("u@x")
    |> rabbitmq.with_password("p/w&q")
    |> rabbitmq.with_vhost("my/vhost")
    |> rabbitmq.formula()
  let assert Ok(mq) = formula.extract(f, cont)
  string.contains(mq.amqp_url, "u%40x") |> should.be_true()
  string.contains(mq.amqp_url, "p%2Fw%26q") |> should.be_true()
  string.contains(mq.amqp_url, "my%2Fvhost") |> should.be_true()
}

pub fn redis_url_encodes_password_test() {
  let cont = synthetic_container([#(#(6379, "tcp"), 32_773)])
  let f =
    redis.new()
    |> redis.with_password("p@ss/word")
    |> redis.formula()
  let assert Ok(r) = formula.extract(f, cont)
  // Redis URL: "redis://:<password>@host:port" - password segment must be
  // percent-encoded so `@` does not break the userinfo split.
  string.contains(r.url, "p@ss/word") |> should.be_false()
}

// ---------------------------------------------------------------------------
// Readiness timeout: an extra wait can extend the overall timeout of a
// formula, but never shortens the default one.
// ---------------------------------------------------------------------------

fn readiness_timeout(f: formula.Formula(output)) -> Int {
  formula.spec(f) |> container.wait_strategy |> wait.timeout_ms
}

fn assert_extra_wait_timeout(
  build: fn(wait.WaitStrategy) -> formula.Formula(output),
) -> Nil {
  let default = wait.timeout_ms(wait.none())
  let extra = fn(ms) { build(wait.none() |> wait.with_timeout(ms)) }
  readiness_timeout(extra(default * 2)) |> should.equal(default * 2)
  readiness_timeout(extra(default / 2)) |> should.equal(default)
}

pub fn postgres_extra_wait_timeout_test() {
  assert_extra_wait_timeout(fn(extra) {
    postgres.new() |> postgres.with_extra_wait(extra) |> postgres.formula()
  })
}

pub fn mysql_extra_wait_timeout_test() {
  assert_extra_wait_timeout(fn(extra) {
    mysql.new() |> mysql.with_extra_wait(extra) |> mysql.formula()
  })
}

pub fn mongo_extra_wait_timeout_test() {
  assert_extra_wait_timeout(fn(extra) {
    mongo.new() |> mongo.with_extra_wait(extra) |> mongo.formula()
  })
}

pub fn rabbitmq_extra_wait_timeout_test() {
  assert_extra_wait_timeout(fn(extra) {
    rabbitmq.new() |> rabbitmq.with_extra_wait(extra) |> rabbitmq.formula()
  })
}

pub fn redis_extra_wait_timeout_test() {
  assert_extra_wait_timeout(fn(extra) {
    redis.new() |> redis.with_extra_wait(extra) |> redis.formula()
  })
}

// ---------------------------------------------------------------------------
// with_spec: customises the container after the formula has configured it.
// ---------------------------------------------------------------------------

fn assert_with_spec(
  build: fn(fn(container.ContainerSpec) -> container.ContainerSpec) ->
    formula.Formula(output),
) -> Nil {
  let default = build(fn(spec) { spec }) |> formula.spec
  let custom =
    build(container.with_label(_, "team", "core"))
    |> formula.spec
  container.labels(custom) |> should.equal([#("team", "core")])
  container.ports(custom) |> should.equal(container.ports(default))
  container.wait_strategy(custom)
  |> should.equal(container.wait_strategy(default))
}

pub fn postgres_with_spec_test() {
  assert_with_spec(fn(customise) {
    postgres.new() |> postgres.with_spec(customise) |> postgres.formula()
  })
}

pub fn postgres_with_spec_applies_every_call_test() {
  let spec =
    postgres.new()
    |> postgres.with_spec(container.with_name(_, "first"))
    |> postgres.with_spec(container.with_label(_, "team", "core"))
    |> postgres.formula()
    |> formula.spec
  container.name(spec) |> should.equal(Some("first"))
  container.labels(spec) |> should.equal([#("team", "core")])
}

pub fn mysql_with_spec_test() {
  assert_with_spec(fn(customise) {
    mysql.new() |> mysql.with_spec(customise) |> mysql.formula()
  })
}

pub fn mysql_with_spec_applies_every_call_test() {
  let spec =
    mysql.new()
    |> mysql.with_spec(container.with_name(_, "first"))
    |> mysql.with_spec(container.with_label(_, "team", "core"))
    |> mysql.formula()
    |> formula.spec
  container.name(spec) |> should.equal(Some("first"))
  container.labels(spec) |> should.equal([#("team", "core")])
}

pub fn mongo_with_spec_test() {
  assert_with_spec(fn(customise) {
    mongo.new() |> mongo.with_spec(customise) |> mongo.formula()
  })
}

pub fn mongo_with_spec_applies_every_call_test() {
  let spec =
    mongo.new()
    |> mongo.with_spec(container.with_name(_, "first"))
    |> mongo.with_spec(container.with_label(_, "team", "core"))
    |> mongo.formula()
    |> formula.spec
  container.name(spec) |> should.equal(Some("first"))
  container.labels(spec) |> should.equal([#("team", "core")])
}

pub fn rabbitmq_with_spec_test() {
  assert_with_spec(fn(customise) {
    rabbitmq.new() |> rabbitmq.with_spec(customise) |> rabbitmq.formula()
  })
}

pub fn rabbitmq_with_spec_applies_every_call_test() {
  let spec =
    rabbitmq.new()
    |> rabbitmq.with_spec(container.with_name(_, "first"))
    |> rabbitmq.with_spec(container.with_label(_, "team", "core"))
    |> rabbitmq.formula()
    |> formula.spec
  container.name(spec) |> should.equal(Some("first"))
  container.labels(spec) |> should.equal([#("team", "core")])
}

pub fn redis_with_spec_test() {
  assert_with_spec(fn(customise) {
    redis.new() |> redis.with_spec(customise) |> redis.formula()
  })
}

pub fn redis_with_spec_applies_every_call_test() {
  let spec =
    redis.new()
    |> redis.with_spec(container.with_name(_, "first"))
    |> redis.with_spec(container.with_label(_, "team", "core"))
    |> redis.formula()
    |> formula.spec
  container.name(spec) |> should.equal(Some("first"))
  container.labels(spec) |> should.equal([#("team", "core")])
}

fn mysql_env(config: mysql.MysqlConfig) -> fn(String) -> Result(String, Nil) {
  let env = config |> mysql.formula |> formula.spec |> container.env
  fn(key) {
    case list.key_find(env, key) {
      Ok(secret) -> cowl.with_secret(secret, Ok)
      Error(Nil) -> Error(Nil)
    }
  }
}

// The mysql image refuses to start when MYSQL_USER is "root".
pub fn mysql_root_user_test() {
  let env =
    mysql.new()
    |> mysql.with_username("root")
    |> mysql.with_password("hunter2")
    |> mysql_env
  env("MYSQL_USER") |> should.be_error()
  env("MYSQL_PASSWORD") |> should.be_error()
  env("MYSQL_ROOT_PASSWORD") |> should.equal(Ok("hunter2"))
}

pub fn mysql_regular_user_test() {
  let env =
    mysql.new()
    |> mysql.with_username("app")
    |> mysql.with_password("hunter2")
    |> mysql.with_root_password("root-secret")
    |> mysql_env
  env("MYSQL_USER") |> should.equal(Ok("app"))
  env("MYSQL_PASSWORD") |> should.equal(Ok("hunter2"))
  env("MYSQL_ROOT_PASSWORD") |> should.equal(Ok("root-secret"))
}

// ---------------------------------------------------------------------------
// Typed output: password and the URL for containers on the same network.
// ---------------------------------------------------------------------------

fn extract(f: formula.Formula(output), ports: List(Int)) -> output {
  ports
  |> list.map(fn(port) { #(#(port, "tcp"), port + 10_000) })
  |> synthetic_container
  |> formula.extract(f, _)
  |> should.be_ok
}

pub fn network_url_requires_network_and_name_test() {
  let network_url = fn(config) {
    extract(redis.formula(config), [6379]).network_url
  }
  redis.new() |> network_url |> should.equal(None)
  redis.new() |> redis.with_name("cache") |> network_url |> should.equal(None)
  redis.new()
  |> redis.on_network_name("net")
  |> network_url
  |> should.equal(None)
}

pub fn network_url_follows_with_spec_test() {
  let cache =
    redis.new()
    |> redis.with_spec(container.on_network(_, "net"))
    |> redis.with_spec(container.with_name(_, "cache"))
    |> redis.formula
    |> extract([6379])
  cache.network_url |> should.equal(Some("redis://cache:6379"))
}

pub fn postgres_output_test() {
  let out =
    postgres.new()
    |> postgres.with_username("app")
    |> postgres.with_database("app")
    |> postgres.with_password("p@ss")
    |> postgres.on_network_name("net")
    |> postgres.with_name("svc")
    |> postgres.formula
    |> extract([5432])
  out.connection_url
  |> should.equal("postgresql://app:p%40ss@127.0.0.1:15432/app")
  out.network_url
  |> should.equal(Some("postgresql://app:p%40ss@svc:5432/app"))
  cowl.with_secret(out.password, fn(p) { p }) |> should.equal("p@ss")
}

pub fn mysql_output_test() {
  let out =
    mysql.new()
    |> mysql.with_username("app")
    |> mysql.with_database("app")
    |> mysql.with_password("p@ss")
    |> mysql.on_network_name("net")
    |> mysql.with_name("svc")
    |> mysql.formula
    |> extract([3306])
  out.connection_url
  |> should.equal("mysql://app:p%40ss@127.0.0.1:13306/app")
  out.network_url
  |> should.equal(Some("mysql://app:p%40ss@svc:3306/app"))
  cowl.with_secret(out.password, fn(p) { p }) |> should.equal("p@ss")
}

pub fn mariadb_output_test() {
  let out =
    mariadb.new()
    |> mariadb.with_username("app")
    |> mariadb.with_database("app")
    |> mariadb.with_password("p@ss")
    |> mariadb.on_network_name("net")
    |> mariadb.with_name("svc")
    |> mariadb.formula
    |> extract([3306])
  out.connection_url
  |> should.equal("mysql://app:p%40ss@127.0.0.1:13306/app")
  out.network_url
  |> should.equal(Some("mysql://app:p%40ss@svc:3306/app"))
  cowl.with_secret(out.password, fn(p) { p }) |> should.equal("p@ss")
}

pub fn mongo_output_test() {
  let out =
    mongo.new()
    |> mongo.with_username("app")
    |> mongo.with_database("app")
    |> mongo.with_password("p@ss")
    |> mongo.on_network_name("net")
    |> mongo.with_name("svc")
    |> mongo.formula
    |> extract([27_017])
  out.connection_url
  |> should.equal("mongodb://app:p%40ss@127.0.0.1:37017/app?authSource=admin")
  out.network_url
  |> should.equal(Some("mongodb://app:p%40ss@svc:27017/app?authSource=admin"))
  cowl.with_secret(out.password, fn(p) { p }) |> should.equal("p@ss")
}

pub fn rabbitmq_output_test() {
  let out =
    rabbitmq.new()
    |> rabbitmq.with_username("app")
    |> rabbitmq.with_password("p@ss")
    |> rabbitmq.on_network_name("net")
    |> rabbitmq.with_name("svc")
    |> rabbitmq.formula
    |> extract([5672, 15_672])
  out.amqp_url
  |> should.equal("amqp://app:p%40ss@127.0.0.1:15672/%2F")
  out.network_url
  |> should.equal(Some("amqp://app:p%40ss@svc:5672/%2F"))
  cowl.with_secret(out.password, fn(p) { p }) |> should.equal("p@ss")
}

pub fn redis_output_test() {
  let out =
    redis.new()
    |> redis.with_password("p@ss")
    |> redis.on_network_name("net")
    |> redis.with_name("svc")
    |> redis.formula
    |> extract([6379])
  out.url
  |> should.equal("redis://:p%40ss@127.0.0.1:16379")
  out.network_url
  |> should.equal(Some("redis://:p%40ss@svc:6379"))
  let assert Some(password) = out.password
  cowl.with_secret(password, fn(p) { p }) |> should.equal("p@ss")
}

pub fn mariadb_builder_smoke_test() {
  formula_contract.run_builder_contract(fn() {
    mariadb.new()
    |> mariadb.with_version("11.8")
    |> mariadb.with_database("myapp")
    |> mariadb.with_username("app")
    |> mariadb.with_password("hunter2")
    |> mariadb.with_root_password("root-secret")
    |> mariadb.on_network_name("test-net")
    |> mariadb.with_name("db")
    |> mariadb.formula()
  })
}

pub fn mariadb_password_not_in_inspect_test() {
  let cfg = mariadb.new() |> mariadb.with_password("supersecret-leak-canary")
  let inspected = string.inspect(cfg)
  string.contains(inspected, "supersecret-leak-canary") |> should.be_false()
}

pub fn mariadb_extra_wait_timeout_test() {
  assert_extra_wait_timeout(fn(extra) {
    mariadb.new() |> mariadb.with_extra_wait(extra) |> mariadb.formula()
  })
}

pub fn mariadb_with_spec_test() {
  assert_with_spec(fn(customise) {
    mariadb.new() |> mariadb.with_spec(customise) |> mariadb.formula()
  })
}

pub fn mariadb_with_spec_applies_every_call_test() {
  let spec =
    mariadb.new()
    |> mariadb.with_spec(container.with_name(_, "first"))
    |> mariadb.with_spec(container.with_label(_, "team", "core"))
    |> mariadb.formula()
    |> formula.spec
  container.name(spec) |> should.equal(Some("first"))
  container.labels(spec) |> should.equal([#("team", "core")])
}

pub fn mariadb_root_user_test() {
  let env =
    mariadb.new()
    |> mariadb.with_username("root")
    |> mariadb.with_password("hunter2")
    |> mariadb_env
  env("MARIADB_USER") |> should.be_error()
  env("MARIADB_PASSWORD") |> should.be_error()
  env("MARIADB_ROOT_PASSWORD") |> should.equal(Ok("hunter2"))
}

pub fn mariadb_regular_user_test() {
  let env =
    mariadb.new()
    |> mariadb.with_username("app")
    |> mariadb.with_password("hunter2")
    |> mariadb.with_root_password("root-secret")
    |> mariadb_env
  env("MARIADB_USER") |> should.equal(Ok("app"))
  env("MARIADB_PASSWORD") |> should.equal(Ok("hunter2"))
  env("MARIADB_ROOT_PASSWORD") |> should.equal(Ok("root-secret"))
}

fn mariadb_env(
  config: mariadb.MariadbConfig,
) -> fn(String) -> Result(String, Nil) {
  let env = config |> mariadb.formula |> formula.spec |> container.env
  fn(key) {
    case list.key_find(env, key) {
      Ok(secret) -> cowl.with_secret(secret, Ok)
      Error(Nil) -> Error(Nil)
    }
  }
}
