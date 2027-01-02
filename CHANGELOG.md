# Changelog

## [2.0.1] - 2027-01-02

### Security

- **PostgreSQL: refuse row-reading functions in attribute notation (`GHSA-57jh-39fx-jrhx`).**
  PostgreSQL lets a single-argument function on a row be called with dot
  notation (`SELECT u.to_json FROM users u`), which bypassed the whole-row
  check in `Lotus.Preflight.Columns` and returned protected columns in clear
  text. Lotus now refuses qualified calls to PostgreSQL row-reading functions
  and aggregates (`to_json`, `to_jsonb`, `row_to_json`, `array_agg`, `record`,
  PostGIS `st_as*`, and others) whenever a column policy applies. This release
  also closes six related column-preflight bypasses (comma joins after
  `JOIN ... ON`, parenthesized joins, `IS [NOT] DISTINCT FROM` and keyword
  aliases before `FROM`, `*` after `DISTINCT ON (...)`, `*` / `TABLE` inside
  row-comparison subqueries, and PostgreSQL 16+ underscore and non-decimal
  integer literals in positional `ORDER BY` / `GROUP BY`). Reported by Tyler
  Graves (@NotACop38).

- **PostgreSQL: handle multiline `E'...'` escape-string continuation and fail
  closed on unreadable `UESCAPE` clauses (`GHSA-j27v-5jq5-hx64`).**
  PostgreSQL continues an `E'...'` escape string into a following `'...'`
  literal separated by whitespace and `--` comments containing a newline;
  `Lotus.Query.Tokenizer` now tracks this continuation and bounds cross-token
  lookbehinds so subsequent SQL cannot be hidden from preflight or read-only
  checks. `Lotus.Source.Adapters.Ecto` now skips comments and ASCII vertical
  tabs around `UESCAPE`, decodes `'c'`, `E'c'`, and `$tag$c$tag$` escape
  literals, fails closed on unreadable `UESCAPE` clauses, and replaces the
  `U&` prefix regex with O(1) tail byte-slicing to avoid regex match-limit
  bypasses on long statements. Reported by Tyler Graves (@NotACop38).

## [2.0.0] - 2026-12-14

Lotus 2.0 runs on a schedule. A schedule runs a saved query or a dashboard on a
cron expression in a time zone, and delivers its results by email, to Slack or
to a webhook; an alert checks a query's result and sends only when it crosses a
line. The scheduler runs on Oban, or on its own without it. Queries and
dashboards get an owner and a tenant, dashboard cards get tabs, and
`Lotus.diff/3` compares the rows of two queries. A statement can be stopped
while it runs, streamed instead of held, and given connection settings for
row-level security. This release also closes many ways round the read-only
check, the visibility rules and the column policies, on every built-in
database, and makes the column check about 11 times faster.

Upgrading: run the v7 migration before you deploy, add `{:req_llm, "~> 1.29"}`
if you use the AI features (it is now optional), and move to Sake 0.7 if you
serve `Lotus.MCP`. What 1.x deprecated is removed. The
[v2 upgrade guide](guides/upgrading-to-v2.md) lists every step.

### Breaking Changes

- **`req_llm` is an optional dependency** (#298). Every app that installed
  Lotus compiled ReqLLM, Req and their providers, AI or not. An app that
  uses the AI features now adds `{:req_llm, "~> 1.29"}` to its deps.
  Without it, Lotus compiles without its AI modules,
  `Lotus.AI.enabled?/0` is `false` even when AI is configured (with a
  warning, once), and the AI functions return
  `{:error, :dependency_missing}`. `Lotus.AI.available?/0` (new) says
  whether the dependency is loaded; `Lotus.AI.enabled?/0` reads the config
  on each call. See the v2 upgrade guide.

- **Removed what 1.x deprecated** (#301). See the v2 upgrade guide.
  - The `Lotus.Source.Adapters.Ecto.SQL.*` delegates: use `Lotus.SQL.*`
    (#294).
  - `Lotus.Preflight.Relations.put/1`, `get/0`, `take/0` and `clear/0`:
    read the `:relations` key of the middleware payload, or call
    `Lotus.Preflight.analyze/4` (#296).
  - `Lotus.Variables.regex/0`: use `Lotus.Variables.extract_names/2`
    (#287).

- **Run the v7 migration: `owner_id` and `tenant_id` on queries and
  dashboards, names unique per tenant, and the schedule tables.** Lotus reads every column of a
  query and a dashboard, so an app must migrate before it deploys v2.0.
  PostgreSQL migrates with `mix ecto.migrate`
  (`Lotus.Migrations.Postgres.V7`); an existing MySQL or SQLite install runs
  the SQL in the v2 upgrade guide. A name that was unique across the table
  is now unique within a tenant, and among the rows without one.

- **`Lotus.MCP` needs Sake 0.7.** An app that serves `Lotus.MCP` changes
  its requirement to `{:sake, "~> 0.7"}`. A task whose tool the
  `:after_list` middleware hides is now answered as a task that does not
  exist. An app on `Sake.Tasks.Store.Ecto` with an existing `sake_tasks`
  table adds the new columns with `Sake.Tasks.Migration.add_execution/1`.

### Security

- **A `NATURAL` join over a table with protected columns is refused.** A
  `NATURAL` join compares the columns both sides share without naming
  them, so the column check can't tell how a protected column is used.
  Join with `ON` and name the columns.

- **Streams and exports on SQLite apply column policies.** The SQLite
  driver doesn't name the columns of the rows it streams, so their values
  reached `Lotus.stream_query/3`, `Lotus.stream_statement/4` and
  `Lotus.Export.stream/4` without the policies, and a CSV export had no
  header. The SQLite adapter no longer declares
  `Lotus.Source.Adapter.Streaming`: Lotus runs the statement once and hands
  its rows over in chunks, with their columns. Under a column policy, Lotus
  now refuses a chunk whose rows don't match its columns, from any adapter.

- **SQLite: visibility rules hold however a statement names a table.**
  Lotus took the tables a SQLite statement reads from the text of
  `EXPLAIN QUERY PLAN`, which names a table by its alias and in the case it
  was written. It now also reads the tables the statement's bytecode opens,
  under the names the schema stores, so a table rule or a table's column
  rule applies to an alias, a schema-qualified name or another letter case.
  `Lotus.Schema.describe_table/3` and `get_table_stats/3` refuse a name
  that is a stored table's in another case.

- **SQLite: the read-only check reads every form of a PRAGMA name.** A
  PRAGMA whose name was a string literal, or a quoted name written next to
  the keyword, could set a value on a read-only source and so change the
  pooled connection. The check now reads those names, and refuses a PRAGMA
  whose name or form it can't read.

- **A window's limit holds whatever the statement ends with.** Lotus pages
  a statement by wrapping it in its own (`SELECT * FROM (...) AS lotus_sub
  LIMIT ... OFFSET ...`, and a count). The statement now stands on lines
  of its own inside the wrapper, and the sanitizer refuses a statement that
  doesn't close every parenthesis it opens, closes one it didn't open, or
  ends inside a comment. Such a statement isn't valid SQL on its own.

- **MCP: a tool that runs a query needs `lotus:query`.** `save_chart`, and
  `add_dashboard_card` with a chart, run the saved query once to check the
  chart's fields, but needed only `lotus:write`. `save_chart` now declares
  both scopes, and `add_dashboard_card` refuses a chart to a token without
  `lotus:query`. A card without a chart still needs only `lotus:write`.

- **Delivery credentials stay out of telemetry and logs.** The schedule,
  delivery and content change events carried each delivery's settings,
  a webhook's authorization and a Slack webhook URL among them. A
  delivery's settings in those events now keep only what its channel
  declares as not `:secret`; any other value reads `"[REDACTED]"`. The
  webhook channel refuses an authorization or header value with a
  character a header can't hold (a pasted line break), and the message of
  a refused header names the header, not its value.

- **A variable's type comes only from a table the caller may see.**
  `Lotus.Storage.Query.compile/3` types a `{{variable}}` from the column it
  is compared with, before the run's visibility check. It now does so only
  when the source and the column's table are visible in the caller's
  `:scope` (new option, which `Lotus.run_query/2`, `Lotus.stream_query/3`
  and `Lotus.can_run?/2` pass); otherwise the variable is text.

- **A hidden table gets the same refusal whether the source can plan the
  statement or not.** When the source failed to plan a statement (an
  unknown column, a value of the wrong type), preflight returned its error
  before the visibility check, so the error could tell what a hidden table
  holds. Preflight now first checks the tables the statement names, and
  refuses one that the rules hide as it refuses a planned statement.

- **SQLite: `EXPLAIN` and `PRAGMA` statements are checked against
  visibility rules.** Lotus skipped the visibility check for a statement
  that starts with `EXPLAIN` or `PRAGMA`, so `PRAGMA table_info(t)` read the
  columns of a hidden table. The SQLite dialect now checks them: `EXPLAIN`
  by the statement it explains, a `PRAGMA` by the table or index it names.
  In a query, `pragma_table_info('t')` and the other `pragma_` functions
  that read one table count as reads of it, and one whose table only a
  query can tell is refused.

- **A cancel lands only on its own statement.** After the database refused
  a `Lotus.cancel/1`, a second cancel could still be on its way when the
  statement returned, and the statement gave its connection back to the
  pool before it landed, where it could stop another caller's statement.
  The statement now waits until no cancel is on its way, and the built-in
  PostgreSQL and MySQL cancels give up after 5 seconds, within that wait.

- **AI suggestions and generation check a statement as running it would.**
  `Lotus.AI.suggest_optimizations/1` read the statement's plan, and the
  generator checked a statement the model wrote, without the caller's
  visibility rules. Both now run the checks of a run first, with the
  caller's `:scope` and `:context`: a statement over a hidden source or
  table gets no plan in the prompt, and a generated one is not taken.

- **Email: the subject is one line.** Without a configured subject, the
  email channel used the run's title (the schedule's name) as it was, and
  some mail encoders write a line break in a header as is. The title now
  has its line breaks made spaces; a configured subject is still refused
  with one, as before.

- **PostgreSQL and MySQL: `EXPLAIN` and table descriptions are checked
  against visibility rules.** As on SQLite, Lotus skipped the visibility
  check for a statement that starts with `EXPLAIN` or `SHOW`. An `EXPLAIN`
  is now checked by the statement it explains. On MySQL, `DESCRIBE t`,
  `EXPLAIN t`, `SHOW COLUMNS FROM t` and `SHOW INDEX FROM t` are checked by
  `t`, `EXPLAIN FOR CONNECTION` is refused, and `DESCRIBE`, which failed on
  every table, now runs. Other `SHOW` statements are unchanged.
  `ANALYSE`, PostgreSQL's other spelling of `ANALYZE`, is refused in
  read-only mode as `ANALYZE` is.

- **PostgreSQL: the read-only check reads a Unicode-escaped name.** A
  denied function written as `U&"..."` with escapes (and an optional
  `UESCAPE`) is the function it spells, and is refused as it is.

- **A CTE name hides a table only where the CTE is in scope.** The text
  readers that back up the plan (PostgreSQL's tables the planner leaves
  out, MySQL's statement reader) took a name for a CTE wherever a CTE of
  that name was defined in the statement. A table read before a later
  CTE of its name, outside the subquery that defines one, or in the body
  of a non-recursive CTE of its own name, now counts as the table.

- **MySQL: a system schema is matched in any case.** MySQL reads
  `INFORMATION_SCHEMA` as `information_schema`, but Lotus matched the
  name as written against its built-in denies. A relation in a system
  schema (`information_schema`, `mysql`, `performance_schema`, `sys`) is
  now also checked in lower case, and every table name too when the
  server folds them (`lower_case_table_names` other than 0).

- **A statement can't change the session settings it runs under.** The
  read-only check refuses `set_config()` and `SET`, but a read-write run
  skips it, so a statement could change a setting a `:before_query` plug
  put in its `:session` (the tenant a row-level security policy reads).
  A statement with session settings now may not change settings, on a
  read-write run too. A statement without them is unchanged.

- **A settings answer the config would not take is ignored.** A
  `Lotus.Settings` module that answered `{:ok, nil}` for `:read_only`
  turned read-only off on PostgreSQL. An answer that doesn't validate now
  keeps the config's value, with a warning.

- **Lotus's own SQL around a statement holds.** The filter and sort
  wrappers (`WITH _base AS (...)`, `WITH _sorted AS (...)`) and
  `Lotus.Source.limit_query/3` put the statement on lines of its own, as a
  window does, so the sanitizer refuses one that doesn't stay inside.
  `limit_query/3` takes only a positive integer, and on PostgreSQL a
  `:statement_timeout_ms` that is not a non-negative integer falls back to
  the default, as on MySQL.

- **MySQL: plans are read in a read-only transaction, and in full.**
  `query_plan/3` (the AI optimizer's plan) ran `EXPLAIN FORMAT=JSON`
  without the read-only session preflight uses; it now runs in the same
  transaction. Preflight reads every table the plan names, also beside a
  query block's tables (select-list and optimized-away subqueries) and in a
  table's attached subqueries.

- **AI: adapter text in prompts is checked, and a discovery error is an
  error.** The query explainer put the adapter's source type in its system
  prompt as it was; now only a plain name does, as for `ai_context`'s
  `:language`. The generator raised a `MatchError` when listing schemas or
  tables failed; it now returns the error.

- **An untrusted adapter's unknown capability value is no capability.**
  `Lotus.Source.Adapter.ai_context/1` raised a `FunctionClauseError` for an
  untrusted adapter that gave a capability any value other than `true` or
  `{false, reason}`. Such a value now reads as unsupported, with the
  generic reason.

- **The result cache keeps read-write runs apart.** A cache hit skips the
  read-only check, and the key didn't hold the run's mode, so a read-only
  run could get back the rows of a statement a read-write run stored (a
  `DELETE ... RETURNING`). The key builders now get `:read_only`, and the
  default one keys a read-write run apart. A read-only run's key is the
  same as before.

- **`Lotus.SQL.Validator.validate/3` checks a statement as a run would.**
  It ran `EXPLAIN` on the statement with no visibility rules, so its answer
  could tell whether a hidden table or column exists. It now first runs the
  checks of a run, with the new `:scope`, `:context` and `:read_only`
  options (the last by default the source's setting), and returns a
  refusal as the run would.

- **PostgreSQL: a rule for a partitioned table holds for its partitions.**
  The plan of a partitioned table names its partitions, which a rule for
  the table didn't match, so a partition read directly wasn't covered.
  Preflight now adds each relation's partitioned ancestors, at any depth.
  Tables that only inherit from another (not partitions) are unchanged.

- **The AI's `get_column_values` needs a source that checks its names.**
  It writes SQL with the table and column names quoted in it, and only a
  source with `Lotus.Source.Adapter.Introspection` checks those names. On
  any other source it now refuses.

- **SQLite and MySQL: a run takes the caller's `:timeout`.** Both dialects
  check a connection out for the whole run without a timeout, so the pool's
  15 seconds bounded it: a shorter `:timeout` didn't stop a statement, and
  a longer one ended it early. The checkout now takes the caller's
  timeout.

- **A dashboard runs a few cards at a time.** `run_dashboard/2` started a
  task for every card at once, so a dashboard with many cards could take
  every connection of the pool. Cards now run at most `:max_concurrency`
  at a time (new option, twice the schedulers online by default), each
  still bounded by `:timeout`.

- **A filter or sort by a protected column is refused on a non-SQL
  source.** The column check reads SQL, so on an adapter with another query
  language a caller's filter or sort by a masked column ran on its values
  before the policy applied to the result. Lotus now refuses a filter or
  sort by a column a restricting policy protects on such a source.

- **CSV exports can escape cells a spreadsheet would run.** A cell that
  starts with `=`, `+`, `-`, `@`, a tab or a carriage return runs as a
  formula when a spreadsheet opens the file. With the new
  `config :lotus, csv_escape_formulas: true`, CSV exports and deliveries
  write such a text cell, and such a header, with a leading `'`. Numbers
  are left alone. It is off by default, so files are unchanged.

- **Webhook and Slack deliveries go only to the URL they name.** They
  followed redirects, so a receiver could send the results to another
  host, plain `http` included. A redirect is now a failed delivery. A
  failed webhook delivery records the status only, not the first 200
  characters of the receiver's answer, which could be another service's.
  A host's `req_options` can still turn redirects on.

- **A card or filter stays on its dashboard, a chart on its query.** An
  update could change a dashboard card's or filter's `dashboard_id`, or a
  visualization's `query_id`, and so move it to another owner's record
  past a plug that checked only the record as stored. Updates now ignore
  those fields. A filter mapping must link a card and a filter of the same
  dashboard.

- **SSL on a server source checks the certificate, and works on MySQL.**
  A PostgreSQL or MySQL source connected from settings with "Use SSL"
  passed `ssl: true` to the driver. MyXQL 0.8 and 0.9 crash on it, so such
  a MySQL source never connected. Lotus now passes the TLS options itself:
  the server's certificate is checked against the system's CAs, or against
  the new "CA certificate" (PEM, which also turns SSL on), and its host
  name too unless "Check the host name" is off, for a certificate that
  names none (one MySQL makes for itself). A PostgreSQL source with "Use
  SSL" alone connects as before.

- **Requires `req_llm` 1.29 or later.** `req_llm` 1.28 and earlier don't
  check the TLS certificate of their WebSocket sessions, so someone on the
  network path could read the API keys and OAuth tokens they send
  (EEF-CVE-2026-107685, critical). Lotus allowed `~> 1.6`; it now requires
  `~> 1.29`, so an app can't resolve a vulnerable version. Run
  `mix deps.update req_llm` if your lock holds an older one.

- **The read-only check reads an external SQL dialect with its own
  lexical rules.** An Ecto dialect that declares a `:dialect_spec` in its
  editor config (ClickHouse: backtick identifiers, `#` comments, backslash
  escapes) was still sanitized, bound and validated as ANSI SQL. So a
  denied function could get past `denied_functions/0` when quoted with
  backticks, or after `\'` or a `#` comment, while a call inside a `#`
  comment was refused. The Ecto adapter now uses the same profile as
  `Lotus.Source.Adapter.lexical_profile/1`. The built-in dialects declare
  no `:dialect_spec` and are unchanged.

- **A sort or grouping by position no longer bypasses a column policy.**
  Lotus refused `ORDER BY ssn` on a protected column but let
  `SELECT ssn FROM users ORDER BY 1` (or `GROUP BY 1`) run, which sorts or
  groups by the real values and so reveals how they order or repeat
  although the result masks them. An integer that is a whole `ORDER BY`,
  `GROUP BY`, `DISTINCT ON`, `ROLLUP`, `CUBE` or `GROUPING SETS` item now
  names the select item at that position of its own query: Lotus refuses
  the statement when that item is a protected column, or when it can't tell
  which item it is (at or after a `*` or `t.*`, past the select list,
  `TABLE t ORDER BY 3`). `SELECT name, ssn FROM users ORDER BY 1` still
  runs.

- **`TABLE t` in a set operation no longer bypasses a column policy.**
  `SELECT name, email FROM orders UNION ALL TABLE users` ran and returned
  the first columns of `users`, a protected one among them, under the
  names `name` and `email`, which no policy matches. `TABLE t` is
  `SELECT * FROM t`, so with `UNION`, `INTERSECT` or `EXCEPT` it is now
  refused as `*` is.

- **A column policy holds whatever case the result names the column in.**
  Lotus matched a result column's name to the column rules by exact case,
  so `SELECT ssn AS "SSN" FROM users` on PostgreSQL, or `SELECT SSN FROM
  users` on MySQL (which returns the name as typed), returned the values
  unmasked. Column rules now match a name in any case, and a regex rule
  matches it as returned or in lowercase. A name that rules match in more
  than one case gets the strictest of their policies, so no column is less
  protected than before. Schema and table names still match by exact case.

- **A rule that allows a column on one table no longer unmasks another
  table's column of the same name.** With `{"orders", "ssn", :allow}` and
  `{"users", "ssn", :mask}`, a statement joining both returned `u.ssn`
  unmasked: the result names the column `ssn` only, and the first rule that
  matched any joined table (orders' allow) applied, both to the result and
  to the check that refuses renamed or wrapped protected columns
  (`upper(ssn)` ran). A result column that is a qualified column as is
  (`u.ssn`, `o.ssn AS ssn`), whose qualifier names one table for sure, now
  gets that table's policy, so `u.ssn` is masked and `o.ssn` shown. Any
  other column (unqualified, through `*`, from a subquery, CTE or set
  operation) gets the strictest policy of the tables the statement touches
  for its name: `:error`, then `:omit`, then `:mask` (`:null`, a fixed
  value, `:sha256`, then a partial mask), then `:allow`. The check before
  the statement runs judges each column the same way.
  `Lotus.Visibility.column_policy_for/4` over several relations returns that
  strictest policy, and `Lotus.Preflight.Columns.result_sources/4` (new)
  says which relation each result column comes from.

- **A comment can no longer turn off the column check or hide a table.**
  Lotus skipped the column visibility check before a statement that starts
  with `EXPLAIN`, `SHOW` or `PRAGMA`, and found the leading word by removing
  comments with regular expressions. On PostgreSQL, where block comments
  nest, `/* a /* b */ SHOW */ SELECT * FROM users` looked like `SHOW` and
  ran unchecked. On MySQL, the tables a statement reads (where `EXPLAIN`
  names system tables poorly) were read with a regular expression that
  stopped at a comment, so `SELECT * FROM /* x */ mysql.user` touched no
  table as far as visibility rules knew. Both now read the statement with
  `Lotus.Query.Tokenizer` under the source's lexical rules, and the check is
  skipped only when the first word of code is one of those commands as a
  whole word.

- **MySQL: a comma join, a subquery or a CTE no longer hides a table from
  the visibility check.** Lotus took the tables a MySQL statement reads
  either from `EXPLAIN` (which names them by alias) or from the statement
  text (only the first table after each `FROM` or `JOIN`), choosing one by
  the names' length or by `mysql.` appearing in the text. So
  `SELECT * FROM test_users u, mysql.db d` read `mysql.db` without the
  built-in deny, and `FROM test_users t, lotus_queries q` read Lotus's own
  table. Lotus now reads every item of every FROM list (comma-separated, joined,
  parenthesized, in subqueries anywhere and in CTEs) and checks the union of
  both lists. An alias, a derived table, a table function or a CTE is not
  taken for a table.

### Added

- **The MCP chart tools take every chart type Lotus Web draws**:
  `timeline` (`x2_field`, each bar's end), `candlestick` (`open_field`,
  `high_field`, `low_field`, `close_field`), `boxplot`, `treemap`,
  `radar`, `radial_bar` (`max_value`, a full ring), and `map` and
  `bubble_map` (`map`: `world` or `us-states`). A timeline and a
  candlestick are refused without the fields they need.

- **A tool loop told of each round** — `Lotus.AI.Tool.run/4` takes `:on_round`, called after each round's response with the usage so far and the tools called; returning `:halt` stops the loop there, so a caller (Lotus Pro's AI data agent) holds a request to a budget of tokens or rounds. `Lotus.AI.credentials/0` gives such a caller the model and API key the AI features use
- **Schedules run what an extension registers** — beside saved queries and dashboards, a schedule may run a target an extension registers by name (`config :lotus, scheduler: [targets: %{...}]`, `Lotus.Schedules.Target`), such as Lotus Pro's workflows: `target_type` and `target_id` on `lotus_schedules` (v7), validated with the schedule, run by the scheduler with the run's actor, and its results delivered or read by an alert as a query's are; an alert's message names it ("the workflow returned 4 rows"). `Lotus.Schedules.list_schedules/1` filters by them.

- **A saved query as the options of a select variable.**
  `Lotus.Storage.QueryVariable` has an `options_query_id`: the id of a
  saved query whose rows are the options, the first column the value and
  the second the label. `get_option_source/1` returns `:saved_query` for
  it. The error of a select with no options now names the three fields:
  `"select must define static_options, options_query or options_query_id"`.

- **`Lotus.diff/3`: how the rows of two queries differ** (#117). It runs
  both queries (each with its own variables and search path) through
  `Lotus.run_query/2`, read only, and matches their rows on a key of one
  column or several: the rows only the second has (`added`), only the
  first has (`removed`), and those both have whose values differ
  (`changed`, with the columns that did). Each query may return up to
  `:limit` rows (10,000 by default). See `Lotus.Diff`.

- **`:after_query` carries the source of each result column.** The payload
  has a new key, `:column_sources`: one entry per column of `:result`, in
  order, `{:relation, {schema, table}}` for a column the column check traced
  to that relation for sure (`u.ssn`, `u.ssn AS ssn`), `:unresolved` for any
  other. It is the decision Lotus applies its own column policies by, so a
  plug with column rules of its own (Lotus Pro's) can apply each column's
  rule from its own relation over a join, and the strictest rule of the
  relations to an `:unresolved` column. Lotus now works the sources out for
  every SQL statement, not only when a column policy applies, and stores
  them with a cached result; a result cached before has every column
  `:unresolved`. A statement run with `window:`, `filters:` or `sorts:`,
  which Lotus wraps in `SELECT * FROM (...)` or `WITH _base AS (...) SELECT
  * FROM _base ...`, has the sources of the statement the caller wrote, for
  this key and for Lotus's own column policies, which applied the strictest
  policy to every column of such a run before. The key is new, so existing plugs are unaffected. See
  "The `:column_sources` payload" in `Lotus.Middleware`.

- **Read-only per data source.** `config :lotus, data_source_read_only:
  %{"staging" => false, "main" => true}` sets whether each source's
  statements may write, over the global `read_only`. A resolver can set it
  on the source itself, in the new `read_only` field of
  `%Lotus.Source.Adapter{}` (`nil`, the default, follows the config), as
  Lotus Pro does for the sources its admins connect. A call's `read_only:`
  still goes over both. `Lotus.Settings` may answer `:data_source_read_only`
  at run time. `Lotus.Config.read_only?/1` and `Lotus.read_only?/1` say what
  a source does. Statements, saved queries, streams and exports follow it;
  dashboards (their cards and filter options), schedules, and the AI and
  MCP paths always run read-only.

- **Stop a running statement.** `Lotus.run_statement/3` and
  `Lotus.run_query/2` take `on_cancel_token: fun`, called with a token as
  the statement starts; `Lotus.cancel/1` stops it from any process. The
  call returns `{:error, "The query was cancelled."}`, an error to
  middleware and telemetry, and the result cache does not store it. A
  source can when its adapter declares the new capability
  `Lotus.Source.Adapter.Cancel` (`cancel_handle/1` and `cancel/2`): the
  built-in PostgreSQL adapter does with `pg_backend_pid()` and
  `pg_cancel_backend/1`, MySQL with `CONNECTION_ID()` and `KILL QUERY`.
  SQLite does not. `Lotus.cancellable?/1` says whether a source can.

- **Ask whether a statement writes.** `Lotus.writes?/2` says whether a
  statement would change data, by the judgement that refuses it in
  read-only mode, without running it, so a UI can ask the person first.

- **Sources connected from settings** (`Lotus.Source.Adapter.Connection`,
  `Lotus.Source.Connections`). An adapter can describe the form that
  connects one of its sources (a host, a port, a user, a password; a URL
  and a key) and build the source from what is typed in. `Lotus.Source.Connections.kinds/0`
  lists the kinds every installed adapter offers, `test/2` tries a form's
  values without keeping them and reports what the database said, and
  `build/3` makes the source a resolver returns. The built-in Postgres,
  MySQL and SQLite adapters declare `"postgres"`, `"mysql"` and `"sqlite"`
  when their library is installed; an Ecto-backed adapter gets the same
  from the `:connection` option of `use Lotus.Source.Adapters.Ecto`, its
  sources each running a repo started by the reconciler. This is what Lotus
  Pro's in-app connections are built on.

- **Settings that change at run time.** `config :lotus, settings: MyModule`
  names a `Lotus.Settings` module that Lotus asks, on each read, for
  `:read_only`, `:default_page_size`, `:data_source_descriptions`, `:ai`,
  `:delivery` and `:cache` over the config: a value replaces the config's, a
  keyword list or map is merged into it, and `:default` (or a raise, which is
  logged) keeps it. `Lotus.Settings.validate/2` checks a value as the config
  would. Lotus Pro uses it for the settings its admins change in the app.

- **Telemetry an audit log can rest on.** Schema introspection events carry
  the caller's `:context` and `:scope` (and `:table` for `describe_table` and
  `get_table_stats`), so a consumer knows who browsed what. AI request events
  carry the `:prompt`, and `:stop` the text of the model's `:response`. Every
  tool call and resource read of `Lotus.MCP` emits `[:lotus, :mcp, :call]`
  with the tool or resource, its arguments, whether it failed, how long it
  took and the actor it ran as. See `Lotus.Telemetry`.

- **What a caller reads, narrowed by middleware.** `Lotus.list_queries/1`,
  `Lotus.Storage.list_queries_by/1`, `Lotus.get_query/2`,
  `Lotus.list_dashboards/1`, `Lotus.list_dashboards_by/1` and
  `Lotus.get_dashboard/2` take `context:` (and `scope:`), and with it fire the
  new `:list_content` event with the `Ecto.Query` they are about to run. A plug
  continues with a narrower query, so a caller lists only what they may read,
  and a get of anything else is `nil` (`Ecto.NoResultsError` from the `!`
  variants); a halt reads nothing. MCP's tools and resources pass the
  principal's context. Without `context:` nothing changes, so Lotus's own
  lookups read everything. Lotus Pro uses it for private queries and
  dashboards. The list functions also take `filter:`, a term Lotus hands the
  plugs as the payload's `:filter` without reading it: what the caller asked
  to list, such as what is shared with them.

- **Send a test.** `Lotus.Delivery.send_test/4` sends sample results to one
  delivery (a channel, a format and its settings) now, after checking it as
  a save does, and returns `:ok` or the channel's reason, for an editor to
  show. `alert: true` sends it as an alert that fired.

- **An email channel.** `"email"` emails each run of a schedule through your
  app's own Swoosh mailer (`config :lotus, delivery: [email: [mailer:
  MyApp.Mailer, from: "reports@example.com"]]`), so Lotus sends nothing
  itself and needs no email service of its own. The email has the
  schedule's name (or the delivery's subject), an alert's status, and each
  result's first rows, with the delivery's format attached; attachments
  over `max_attachment_bytes` (10 MB) are left out, and the body says so.
  Up to 50 recipients, each checked. Without Swoosh, a mailer or a from
  address, the channel is not available and says what is missing; the app
  logs it at start when email is set up but cannot send. Swoosh is a new
  optional dependency.

- **A Slack channel.** `"slack"` posts each run of a schedule as a message in
  a Slack channel, through an incoming webhook (`config["webhook_url"]`):
  the schedule's name, an alert's status, and each result's first ten rows
  as a table, within Slack's limits. It needs Req, like the webhook.

- **Channels an editor can draw.** `Lotus.Delivery.Channel` has three
  optional callbacks: `label/0` (the channel's name for people),
  `settings/0` (the fields of a delivery's settings, with their type: URL,
  secret, list of addresses, select…) and `available/0` (whether the channel
  can send in this app, or what it is missing). `Lotus.Delivery.channel_specs/0`
  lists every channel with them, for Lotus Web to draw a form for each
  instead of JSON. A delivery to a channel that is not available is refused
  when the schedule is saved, and fails with the reason when it runs. The
  webhook says its fields (URL, and an authorization header, which its
  settings now take as `"authorization"`) and is not available without Req.

- **`:on_tool_call` on the AI functions.** `Lotus.AI.generate_query_with_context/1`,
  `generate_query/1`, `suggest_optimizations/1` and `explain_query/1` take a
  function called as each tool the model asks for starts and stops (its
  name, arguments, result and duration), so an interface can show the work
  while the request is still going. `explain_query/1` also takes
  `:on_text`, called with each piece of the explanation as the model
  writes it (the rounds of its tool loop stream). See `Lotus.AI.Tool.run/4`.

- **Alert conditions of your own, or Lotus Pro's.** A condition registered
  by name (`config :lotus, alerts: [conditions: %{"change" => MyMod}]`,
  behaviour `Lotus.Schedules.Alert.Condition`) can be a rule's `condition`,
  next to the built-in ones. It checks the rule's settings when the schedule
  is saved (the new `options` map of `Lotus.Storage.ScheduleRule`), and on
  each run reads the result and the schedule's `state`, with the last run's
  value, so it can fire on a change. Status, deliveries and errors work as
  for the built-in conditions.

- **A dashboard card can be a Lotus Pro card.** `card_type: :pro` is for
  the cards Lotus Pro adds (action buttons, for example). Its `content` names
  which one (`%{"kind" => "action", ...}`, required) and holds its settings,
  and it may read a query. Lotus Web asks Pro to draw it. Running and
  exporting a dashboard take its `:query` cards only, so a Pro card is never
  run. No migration: `card_type` is a string column.

- **Alerts on query results.** A query schedule with a `rule` checks one
  value of the result on each run and sends its deliveries when the status
  changes (`Lotus.Schedules.Alert`).
  - Conditions: `"above"`, `"below"` or `"equals"` a threshold, for a column
    of the first row or the row count, and `"any_rows"` / `"no_rows"`.
  - It sends when the condition starts holding, and when it stops unless
    `notify_recovery: false`; not on every run while it holds.
  - The schedule's `state` keeps the status, the last value, and when it
    fired and recovered. A run that fails records the error and leaves the
    status as it was.
  - Deliveries get the change as `alert` on `Lotus.Delivery.Content`; the
    `"json"` and `"html"` formats and the webhook include it.

- **Schedules deliver their results.** A schedule's `deliveries` each name
  a channel, a format and the channel's settings.
  - Formats: `"csv"` (a file per result), `"json"` and `"html"` (a table
    per result, escaped).
  - The `"webhook"` channel POSTs the attachments as JSON to an `https` URL
    with optional headers. It uses Req, a new optional dependency.
  - Your app or Lotus Pro registers more channels and formats by name
    (`Lotus.Delivery.Channel`, `Lotus.Delivery.Format`), an email channel
    for example.
  - Each delivery's outcome is recorded on the run. A failed delivery fails
    the run, and a retry sends only what failed.
  - `[:lotus, :delivery, ...]` telemetry brackets each delivery.

- **Schedules: run a saved query or a dashboard on a cron expression, in a
  time zone, once per cluster.** `Lotus.Schedules` creates, lists and
  updates them and lists their runs. `cron` is read as the wall clock of
  `time_zone`, so "08:00 Lisbon" stays 08:00 through daylight saving.
  - With Oban, its cron plugin runs `Lotus.Scheduler.Oban.TickWorker`
    every minute, and each run is an Oban job with retries
    (`executor: Lotus.Scheduler.Oban`).
  - Without Oban, `scheduler: [enabled: true]` starts `Lotus.Scheduler`.
  - Either way a node claims a run by inserting it into
    `lotus_schedule_runs`, unique per schedule and slot, so each slot runs
    once on PostgreSQL, MySQL and SQLite with no other coordination.
  - Runs refresh the cache, have no actor unless the `:actor` callback
    gives one, and emit `[:lotus, :schedule, :run, ...]` telemetry.
  - Nothing runs unless configured. New dependencies: `crontab` and `tz`
    (time zone rules, used per call, without setting the global
    database); Oban is optional. See the Scheduling guide.

- **Stream a query's rows instead of holding them.**
  `Lotus.stream_query/3` and `Lotus.stream_statement/4` hand a function an
  `Enumerable` of `%Lotus.Result{}` chunks (`:chunk_size`, 1000 by
  default), and `Lotus.Export.stream/4` builds CSV or JSONL on top of them.
  The statement goes through the same checks as a run, before the first
  row. The column policies and `:after_query` (with origin `:streamed`)
  apply to every chunk, so masking still holds. Streams bypass the result
  cache, and run and query telemetry report the rows streamed. Adapters
  that declare the new `Lotus.Source.Adapter.Streaming` capability read
  rows as they are consumed; the built-in PostgreSQL, MySQL and SQLite
  adapters do, with `Ecto.Adapters.SQL.stream/4`. Other adapters run the
  statement once and hand the rows over in chunks.

- **Connection settings for one statement, for row-level security.**
  `%Lotus.Query.Statement{}` has a `:session` map that a `:before_query`
  plug fills from the actor, such as `%{"app.tenant_id" => "acme"}`. An
  adapter that declares the new `Lotus.Source.Adapter.Session` capability
  applies it inside the statement's transaction, so a database policy reads
  it with `current_setting/2`. `Lotus.Source.Adapters.Postgres` declares it
  and takes custom settings (`prefix.name`) only. The settings key the
  result cache and carry over to the count run of a page. A source that
  can't apply them refuses the statement instead of returning unfiltered
  rows.

- **AI requests can be refused, grounded and observed.**
  - The new `:before_ai_request` middleware event fires before
    `Lotus.AI.generate_query/1`, `generate_query_with_context/1`,
    `suggest_optimizations/1` and `explain_query/1` call the model, with the
    feature, model, data source, user prompt, system prompt, `:context` and
    `:scope`. A halt returns `{:error, {:halted, reason}}` and nothing reaches
    the model. A plug that continues with another `:system_prompt` has it
    sent, so a host can add instructions or grounding context.
  - The new `[:lotus, :ai, :request, :start | :stop | :exception]` telemetry
    events bracket each request, with token counts as measurements and the
    tools the model called.

- **An adapter can report what a statement cost.** `execute_query/4` may
  return `:cost` with `:bytes_scanned`, `:bytes_billed`, `:rows_scanned`
  and `:credits` (`t:Lotus.Source.Adapter.cost/0`). Lotus puts it in the
  result's `meta.cost` and adds it to the measurements of
  `[:lotus, :query, :stop]`, which a cache hit doesn't emit, so summing
  them counts each statement the engine ran once. No built-in adapter
  reports one; a warehouse adapter that bills per byte or credit can.

- **A card can be on a tab.** A dashboard card's `layout` has `tab` (`nil`
  by default, the first tab): the id of a tab of the dashboard, whose tabs
  Lotus Web keeps in the dashboard's `settings` (`"tabs"`). The layout is
  stored as it is, so no migration.
- **A card can start folded.** A dashboard card's `layout` has `folded`
  (`false` by default): the card starts folded to its title, as Lotus Web
  shows it, and a viewer can open it. Layouts saved before read as open.

- **`Lotus.MCP.Host`**, a Sake middleware with which the server that
  serves `Lotus.MCP` says who may use Lotus and as which actor
  (`authorize:` and `actor:`), instead of `config :lotus, :mcp`. Lotus Web's
  `Lotus.Web.MCP` declares it with the dashboard resolver, so a host
  serving it no longer sets `config :lotus, :mcp` for those two. Where
  `config :lotus, :mcp` sets a key, it still wins, so an existing setup is
  unchanged (#332).
- **A missing Sake is reported.** When `config :lotus, :mcp` is set but
  Sake isn't a dependency, Lotus logs a warning when it starts, instead of
  `Lotus.MCP` silently not existing.
- **Filters that match text as written: `:contains`, `:starts_with` and
  `:ends_with`.** They take plain text, not a `LIKE` pattern: a `%` or `_`
  in it is that character, so "contains `user_id`" no longer also finds
  `userXid`, and "contains `_`" no longer finds every row. They ignore case
  ("ann" finds "Ann" and "ANNA"). On PostgreSQL, MySQL and SQLite they are
  `LOWER(col) LIKE LOWER(?) ESCAPE '!'`. `:like` is unchanged.
  `Lotus.Query.Filter.text_operators/0` lists them.

  An adapter outside Lotus that does not implement
  `supported_filter_operators/1`, and an Ecto dialect without
  `supported_filter_operators/0`, is not taken to support them, since its
  engine may not take that SQL; it declares them when it does.

- **An owner and a tenant on queries and dashboards.** `owner_id` and
  `tenant_id` hold ids the host supplies; Lotus stores them and filters by
  them but never decides them, so an install that sets neither behaves as
  before. They are the `:owner_id` and `:tenant_id` options of
  `create_query/2`, `update_query/3`, `create_dashboard/2` and
  `update_dashboard/3`, not attributes, so form params passed as `attrs`
  can't move content to another tenant. `list_queries_by/1` and
  `list_dashboards_by/1` filter by them: an id, `nil` for none, or a list
  (`tenant_id: ["acme", nil]`). See "Owner and tenant" in `Lotus.Storage`.
- **A `:before_content_change` plug may change the changeset.** Lotus writes
  the changeset the last plug continued with, so a plug can stamp an owner
  or a tenant from the `:context`. A changeset of another record is
  ignored, as `:before_query` ignores a rewrite that isn't a statement.

### Changed

- **The column policy check of a SQL statement is about 11 times faster.**
  `Lotus.Preflight.Columns` reads a statement's words by matching bytes
  instead of running regexes, lowers only the words that need it, and walks
  the statement once to note its clauses and once to check it, asking the
  policies only about names a column rule can match. Its own work on a
  134-byte statement takes about 13 µs instead of 150, and stays linear in
  the statement's size (see `bench/preflight_columns.exs`). It decides as
  before, but for a word with a non-ASCII character that is no letter
  (`ssn€`), which it now reads, as the databases do, as part of a name, and
  SQLite's `[name]`, whose doubled `[` it no longer reads as an escape.

- **`Lotus.Query.Tokenizer` is a byte-level scanner, 50 to 80 times
  faster.** It walked the statement one character at a time, tried every
  delimiter of the profile at every character and copied each character
  into the result. It now skips code with a jump table on the bytes that
  can start a delimiter, runs one loop per region, and returns tokens that
  are sub-binaries of the statement, without regular expressions. A
  megabyte of mixed SQL takes about 10 ms instead of 600 to 800 ms, and
  10 MB about 140 ms instead of 9 to 15 s; `bench/tokenizer.exs` measures
  it. The token shapes and the API are unchanged. `Lotus.Query.Tokenizer.Profile`
  gained `:escape_string_prefix?`, `:bracket_identifiers?`,
  `:dash_comment_needs_space?`, `:executable_comments?` and
  `:line_comment_ends_at_cr?`, set by the built-in profiles below, and
  `from_dialect_spec/2` reads `:space_after_dashes`.

- **Breaking: adapter capabilities are declared behaviours.**
  `Lotus.Source.Adapter` is now the core behaviour with the nine required
  callbacks. The optional callbacks moved to five capability behaviours —
  `Lotus.Source.Adapter.Introspection`, `Preflight`, `Binding`, `Shaping`
  and `Editor` — and the compiler checks that a declared capability is
  implemented completely. Lotus calls a capability's callbacks only when
  the adapter declares its behaviour, settled once when the adapter is
  built and kept in the new `:capabilities` field of `%Adapter{}`, instead
  of checking `function_exported?/3` on every call. An adapter that exports
  `apply_filters/3` without `@behaviour Lotus.Source.Adapter.Shaping` loses
  filtering, and Lotus logs a warning. `use Lotus.Source.Adapters.Ecto`
  declares every capability, so Ecto-backed adapters don't change. The new
  `mix lotus.adapter.check` task lists the capabilities a module declares.
  See the [v2.0 upgrade guide](guides/upgrading-to-v2.md) (#299).

- **Sake's `sake_tasks` table is always hidden**, like its `sake_oauth_`
  tables. Sake keeps MCP task results there, with the principal each belongs
  to, so anyone who could query Lotus could read other people's results
  unless the host hid the table by hand. It is now denied in every source
  and schema, whatever your rules: discovery leaves it out and a statement
  that reads it is refused (#332).

### Fixed

- **Testing a connection works with DBConnection 2.10.3 and later.** That
  release wraps a pool's options in `DBConnection.SensitiveData`, and the
  connection test handed the wrapped options to the driver, which failed
  with `DBConnection.SensitiveData does not implement the Access
  behaviour`.

- **A run inside the caller's transaction leaves it as it found it.**
  Lotus sets a query's read-only mode, statement timeout and search path
  with `SET LOCAL`, which lasts until the outermost transaction ends, and
  Ecto opens no savepoint for a nested transaction. A run inside a host's
  own `Repo.transaction` left all three set, so what the host ran next was
  read-only, under the query's timeout, and resolved names in the query's
  schemas. PostgreSQL now runs the statement, its plan and its preflight in
  a savepoint there: a read-only run rolls back to it, and a run that writes
  sets the timeout and search path back. The same holds in the Ecto
  sandbox, whose transaction `Repo.in_transaction?/0` does not report: a
  host's tests that ran a query with a search path no longer find the
  rest of the test under it.

- **Lotus Pro 1.0's tables are hidden, as Pro 0.1's were.** The built-in
  denies named `lotus_access_policies` and `lotus_pro_migrations`, so the
  tables Pro 1.0 added (`lotus_pro_members`, `lotus_pro_audit_events`,
  `lotus_pro_public_links`, `lotus_pro_data_rules` and the rest) showed in
  the schema browser and could be queried. Every `lotus_pro_` table is now
  denied, in any schema, and so are the bookkeeping tables of
  phoenix_mountable (`phoenix_mountable_schema`,
  `phoenix_mountable_backfills`), which Lotus Pro installs with.

- **MySQL refuses a read-only query inside the caller's transaction.**
  MySQL makes only the next transaction read-only, so a read-only query
  run inside a host's own `Repo.transaction` ran with writes allowed, with
  only the deny list of keywords in the way. It now returns an error that
  says so; run it outside the transaction, or with `read_only: false`. See
  "Queries inside your own transaction" in the configuration guide.

- **A bare regex in `table_visibility` matches the table in every schema.**
  The guide and `Lotus.Visibility` show `deny: [~r/^audit_/]`, but the
  matcher dropped a regex that was not in a `{schema, table}` tuple, so the
  rule hid nothing. It now matches like a bare table name.

- **An optional block inside a JSON array is a block again.** Since the
  tokenizer's rewrite (#385), `[[` opened a block only where no single `[`
  was open, so in an Elasticsearch request
  `"filter": [{"term": …} [[, {"range": …}]]]` the block was plain
  brackets: without its variable the request failed with "Missing required
  variable", and with it the brackets stayed and broke the JSON. It worked
  on 1.3. JSON profiles have `json_blocks?` (new in
  `Lotus.Query.Tokenizer.Profile`): `[[` right after a JSON value (`}`,
  `]`, `"`, a digit or a letter) opens a block even inside an array, since
  in valid JSON no `[` follows a value. After `[`, `,`, `:` or `{` the
  bracket rule still decides, so `"coordinates": [[1, 2], [3, 4]]` stays an
  array.

- **Table aliases are read from code only.** The alias map that turns the
  aliases `EXPLAIN` reports back into table names (SQLite, MySQL) was read
  with regular expressions, so a `FROM x y` inside a string, a quoted
  identifier or a comment added a wrong alias, and a `--` inside a string
  (`SELECT '--' AS a FROM users u`) dropped the rest of the line. It is now
  read with `Lotus.Query.Tokenizer` under the source's rules, and takes
  MySQL's backquoted names. The `strip_sql_comments` helper leaves comment
  markers inside strings alone, and reads a block comment as a space.

- **The tokenizer follows each dialect's lexical rules more closely.** Each
  of these hid code from the read-only and single-statement checks, or
  took template syntax out of SQL:
  - PostgreSQL `E'...'` strings take backslash escapes, so the `\'` in
    `E'it\'s; {{x}}'` no longer ends the string. The `E` must stand alone
    (`nameE'x'` is a plain string).
  - A PostgreSQL dollar quote cannot start inside an identifier:
    `SELECT foo$bar$ FROM t WHERE a = $1` is code, not a string running to
    the end. Tags may hold non-ASCII letters.
  - A carriage return ends a PostgreSQL line comment, as the server reads
    it, so `-- x\rDROP TABLE t` shows the `DROP`.
  - `[[` after an identifier character or the keyword `ARRAY`, or inside
    an open `[`, is a bracket, not an optional block, and `]]` closes a
    block only once the single `[` brackets in it are closed. So
    `ARRAY[[1,2],[3,4]]`, `arr[1][2]` and `[[AND x = arr[y[1]]]]` keep
    their SQL.
  - MySQL's `--` starts a comment only before whitespace or a control
    character: `5--1` is code.
  - MySQL's executable comments (`/*! ... */`, `/*!50000 ... */`,
    MariaDB's `/*M! ... */`) are code, since MySQL runs them; a statement
    hidden in one is now seen by the read-only check. Optimizer hints
    (`/*+ ... */`) stay comments.
  - SQLite's `[bracketed identifiers]` are identifiers, so a `--`, a quote
    or a `{{x}}` inside one is part of the name.

- **Sources a resolver adds at runtime are sources everywhere.**
  `Lotus.list_data_source_names/0`, which the dashboard's source pickers,
  the MCP server and the AI assistant list from, and the check of a
  query's `data_source`, read only `config :lotus, data_sources:`: a source
  the configured `source_resolver` connected at runtime could be queried
  but not picked, listed or saved on. They now ask the resolver
  (`Lotus.Source.list_source_names/0`, new).

- **`delivery: [email: …]` and `delivery: [slack: …]` are valid config.**
  The email and Slack channels read their settings from them, as their docs
  say, but the config schema named neither, so an app that set them failed
  to start with `unknown options [:email]`. Both are declared now, with
  their keys (`:mailer`, `:from`, `:max_attachment_bytes`; `:req_options`),
  and `Lotus.Settings` can change them at run time.

- **A column of another table that shares a protected column's name is no
  longer refused.** Lotus matched a protected column by its bare name, so
  with `users.ssn` protected, `SELECT o.ssn AS order_ssn FROM orders o JOIN
  users u ON ...` was refused although `orders.ssn` has no policy. A name
  qualified by an alias or table name (`o.ssn`, `orders.ssn`,
  `public.orders.ssn`) that is bound exactly once in the statement's FROM
  and JOIN clauses, to a table preflight found, now reads that table's
  column and is checked against that table's policy alone. An unqualified
  name, an alias bound twice or standing elsewhere, a CTE, a derived table
  or a function is still taken for the protected column.

- **Column policies no longer refuse two kinds of statements that read no
  whole row.** With a column policy on a table, Lotus refused, as "reads
  whole rows":
  - a sort by an output column named like a table
    (`count(*) AS users ... ORDER BY users`). A whole `ORDER BY` item that
    names an output column of its own query now passes, as the database
    sorts by the column. Inside an expression, in `GROUP BY` or in a window,
    the name is still taken for the row;
  - the alias of `generate_series` or `generate_subscripts` in FROM
    (`generate_series(...) AS week`, `AS w(week)`), which names a number or a
    time. Any other function's alias is still taken for a row, since the
    check can't know what a function returns.

- **A conversation that holds an explanation, optimization suggestions or a
  provider error no longer crashes the next request.**
  `Lotus.AI.Conversation.build_context_messages/4` raised a `CaseClauseError`
  on roles other than `:user`, `:assistant` and `:error`, so asking the
  assistant anything after "Explain query" or a failed call to the provider
  failed. An explanation is now kept as the assistant's message and the
  other roles are left out.

- **The AI functions report every round's tokens.** When the model called
  tools before answering, `:usage` counted only the last round. It is now
  the sum of every call made to the provider.

- **A variable bound to a column of an unqualified table is typed from the
  table the statement reads.** Lotus looked the column up in the first
  schema of the search path, or `public` without one. On MySQL, which has
  no `public` schema, no such variable was ever cast: a `binary(16)` UUID
  matched nothing and `"true"` against a `tinyint(1)` matched the `false`
  rows. On PostgreSQL, a table in a later schema of the search path (say
  `public` under `reporting, public`) raised a Postgrex encoding error. The
  lookup now resolves the table the way schema discovery does: through every
  schema of the search path, or the source's default schemas (the database,
  on MySQL). `Lotus.run_query/2` also types variables under its runtime
  `search_path` override, not only the query's stored one. A MySQL variable
  on an unqualified table is now cast like a PostgreSQL one, so a value that
  doesn't fit its column (`"abc"` for an `int`) is refused instead of
  matching nothing (#339).

- **A raw 16-byte UUID whose bytes happen to be valid UTF-8 renders as a
  UUID.** Postgrex returns a `uuid` column, and MyXQL a `binary(16)` one, as
  16 raw bytes. `Lotus.Normalizer` took those bytes for a UUID only when
  they were not valid UTF-8, so about one v4 UUID in 15,000 came back as a
  garbled string instead (in Lotus Web's results, exports and the JSON
  API). Bytes that are valid UTF-8 but not printable are now taken for a
  UUID too. That covers every UUIDv7 and nearly all such v4s; about one v4
  UUID in 120,000 is still printable and still comes back raw. Telling those apart
  needs the result's column types, which `Lotus.Result` doesn't carry yet.

- **A MySQL variable compared with a `char(36)` or `char(32)` column now
  matches.** Lotus typed those columns as UUIDs and bound the value as 16
  raw bytes, which no text column equals, so the query returned no rows and
  no error. They are text columns now and the value is bound as given; only
  `binary(16)` is still a UUID column (#335).

- **`Lotus.Normalizer` no longer raises on a struct it has no impl for.**
  The protocol had an `Any` impl meant as an `inspect/1` fallback but never
  set `@fallback_to_any`, so such a struct raised `Protocol.UndefinedError`
  wherever results were normalized (`Result.to_encodable/1`, exports, MCP).
  It now falls back to `inspect/1` as intended. PostgreSQL `macaddr`,
  `line`, `tsvector` and multirange values, which Postgrex returns as
  structs Lotus had no impl for, now render as PostgreSQL writes them
  (#334).

## [1.3.0] - 2026-10-17

Lotus gets an MCP server, `Lotus.MCP`, built on Sake 0.4: an MCP client such
as Claude Code signs in through the host's own login and explores, queries,
charts and builds dashboards as that person. Discovery now reports foreign
keys, column comments, row estimates and source descriptions, so the AI
assistant and MCP clients join on real keys. This release also closes several
security gaps: column policies bypassed by renaming a column, read-only runs
that left session state behind, cached entries served under old visibility
rules, and Lotus Pro's and Sake's OAuth tables readable through discovery.
Sake is optional. A statement that relied on a closed gap (renaming or
filtering on a protected column, `SET` in a read-only run) is now refused.

### Added

- **An MCP server, `Lotus.MCP`.** With `{:sake, "~> 0.4"}` in the host's
  deps (an optional dependency of Lotus), an MCP client such as Claude
  Code connects to the host app, signs in through the host's own login
  (Sake's OAuth 2.1 authorization server), and works with Lotus as that
  person. The server has tools for each of three scopes:
  - `lotus:read`: list data sources, schemas, tables, columns, saved
    queries and dashboards.
  - `lotus:query`: run read-only statements, saved queries (with
    variables) and dashboards (with filter values), a page of rows at a
    time, and read a column's distinct values.
  - `lotus:write`: save and change queries, set a saved query's chart in
    the config Lotus Web renders (checked against the query's columns),
    create dashboards and add query, text and heading cards to them.

  Saved queries and dashboards are also MCP resources. Every statement
  runs read-only, whatever `config :lotus, read_only:` says, and goes
  through the visibility rules and middleware with the signed-in person
  as the actor. A statement that writes is refused when saved, too. No
  tool deletes anything. `config :lotus, :mcp` takes:
  - `:authorize` (required): who may use Lotus over MCP. Without it,
    nobody may.
  - `:actor`: maps the principal to `:context` and `:scope`.
  - `:data_sources`: limits the sources exposed, saved queries and
    dashboard cards included.
  - `:max_rows`.

  See the new MCP guide, which also sets out what read-only does not
  cover.

- **Foreign keys and column comments in `describe_table/3`.** A column
  carries `:references` (`%{schema, table, column}`, the column a foreign
  key references) and `:comment` where the source has them: PostgreSQL
  and MySQL report both, SQLite foreign keys. A reference to a table or
  column the caller may not see is left out. Source adapters add them in
  their `describe_table/3`. The AI assistant and the MCP server's
  `describe_table` show them, so the model joins on real foreign keys.
- **`Lotus.table_row_estimates/2`**, with a new optional adapter callback
  `table_row_estimates/2`: an estimated row count of every visible table
  from the engine's statistics, in one cheap query (PostgreSQL's
  `reltuples`, MySQL's `TABLE_ROWS`, SQLite's `sqlite_stat1` after
  `ANALYZE`). The AI assistant's and the MCP server's `list_tables` show
  them as `approx_rows`.
- **`config :lotus, data_source_descriptions: %{name => description}`**,
  shown by the AI assistant's and the MCP server's `list_data_sources`;
  `Lotus.data_source_description/1` reads one.
- **`source_visible?/2`, an optional `Lotus.Visibility.Resolver`
  callback**, hides a whole data source from a scope: execution refuses
  it, discovery shows nothing in it, and the AI assistant's and the MCP
  server's `list_data_sources` leave it out.
  `Lotus.Visibility.source_visible?/2` asks it.
- **`denied_functions/0`, an optional Ecto dialect callback**: functions
  a read-only statement may not call. The PostgreSQL, MySQL and SQLite
  dialects list theirs.

### Changed

- **Lotus Pro's tables and Sake's OAuth tables are always hidden.**
  `lotus_access_policies`, `lotus_pro_migrations` and every
  `sake_oauth_` table (the OAuth server of `Lotus.MCP`) are denied in
  every source and every schema, whatever the adapter and your rules,
  like Lotus's own storage tables: discovery leaves them out and a
  statement that reads them is refused. Before, an MCP client or the AI
  assistant could list them and read the token hashes and policies.
- `describe_table/3` reports a primary key column as not nullable,
  whatever the engine says (SQLite reports an `INTEGER PRIMARY KEY` as
  nullable), and the SQLite adapter marks every column of a composite
  primary key, not only the first.

### Fixed

- **Column policies can no longer be bypassed by renaming a column**
  ([#321](https://github.com/elixir-lotus/lotus/issues/321)). Policies
  apply by result column name, so a SQL statement that renames, wraps or
  reads a protected column outside the select list (`ssn AS s`,
  `upper(ssn)`, `ssn::int`, `WHERE ssn = ...`), reads whole rows of its
  table, or renames its columns with an alias list or a set operation is
  refused before it runs. Filtering or sorting on a protected column is
  refused too. See "A protected column must keep its name" in the
  visibility guide.
- **A read-only run leaves nothing behind on the connection**
  ([#322](https://github.com/elixir-lotus/lotus/issues/322)).
  Sanitization refuses commands that change the session or the
  transaction (`SET`, `RESET`, `LISTEN`, `PREPARE`, `DECLARE`, `COPY`,
  `DO`, `COMMIT`, `USE`, ...), PRAGMAs that set a value, MySQL's
  `INTO OUTFILE`, and each dialect's side-effecting functions
  (PostgreSQL's `set_config`, advisory locks, `pg_cancel_backend`,
  `pg_terminate_backend`, `dblink*`, `lo_*`, file functions,
  `query_to_xml`, ...; MySQL's `GET_LOCK`, `LOAD_FILE`, `SLEEP`; SQLite's
  `load_extension`). On PostgreSQL a read-only run rolls back instead of
  committing, so a session setting it made is undone.
- **The AI assistant's `ListDataSources` and `ValidateStatement` honour
  the actor** ([#323](https://github.com/elixir-lotus/lotus/issues/323)).
  `ListDataSources` lists only the sources `source_visible?/2` allows.
  `ValidateStatement` runs the checks execution runs first (sanitization,
  the source, preflight, protected columns) for the actor's scope, so a
  statement that touches a hidden table fails as it would on execution,
  before the database can say whether the table exists.
- **PostgreSQL preflight sees a table the planner proved empty.** The plan
  of `SELECT * FROM t WHERE false` (or a `{{var}}` neutralized to
  `= NULL`) has no scan of `t`, so preflight missed it and the statement
  returned a hidden table's columns. The tables a statement names in
  FROM and JOIN now count too.
- **A cached result or discovery list follows rule changes**
  ([#326](https://github.com/elixir-lotus/lotus/issues/326)). A hit used
  to skip preflight and the statement checks, so after a visibility rule
  changed, entries stored under the old rules were served until they
  expired: unmasked values, a newly denied table's rows, a hidden table in
  a table list. Each entry now carries a fingerprint of the rules it was
  checked under, and a hit is served only while the caller's rules match
  it; otherwise the call runs as on a miss and replaces the entry. The
  check asks the visibility resolver and queries no database.
- `Lotus.AI.Actions.GetColumnValues` runs its statement read-only, as
  the other actions do, and returns no values for a column an `:omit`
  policy hides instead of raising.

## [1.2.0] - 2026-10-01

Sources get supervised processes and a cache that stays correct across
nodes, an Ecto source can be a repo started at runtime, the template layer
reads tokens instead of raw text, and the SQL helpers move to `Lotus.SQL`.
The old module names and the process-dictionary relations API still work,
with deprecation warnings, until v2.0. No host code has to change.

### Added

- **Ecto sources can point at a repo started at runtime.**
  `Lotus.Source.Adapters.Ecto.wrap/2` and the per-dialect adapters accept
  `%{repo: MyApp.Repo, dynamic: target}` next to the bare repo module, where
  `target` is what `Ecto.Repo.put_dynamic_repo/1` takes, a pid or an atom,
  or a `{:via, _, _}` or `{:global, _}` name resolved on every call. Every
  callback that touches the repo routes through the new
  `Lotus.Source.Adapters.Ecto.with_repo/2`, which sets the dynamic repo for
  the duration of the call and restores the one the calling process had.
  `can_handle?/1` claims the map form for the adapter that owns the repo
  module's Ecto adapter, so the map also works as a `data_sources` entry.
  Hosts with static repos are unchanged. The source adapters guide shows a
  per-source repo started through the source lifecycle without overriding a
  single query callback.

- **The cache contract says what reaches the other nodes, and invalidations
  now do.** `Lotus.Cache.Adapter` documents the reach of every callback and
  gains an optional `scope/1` callback that says, for `delete/1` and for
  `invalidate_tags/1` separately, whether one call reaches the calling
  node only (`:node`) or every node (`:cluster`). `Lotus.Notifier` relays
  notifications between nodes over OTP process groups (`:pg` in the
  `kernel` application), starts first under `Lotus.Supervisor`, and offers
  `listen/1`, `unlisten/1`, `notify/3` and `listeners/1`. When an operation
  is node-local, `Lotus.Cache.delete/1` and `Lotus.Cache.invalidate_tags/1`
  apply locally and notify the `:cache` topic, and `Lotus.Cache.Relay`
  applies the same call on every other node in its own task, so `Lotus.invalidate_scope/1`
  and `Lotus.Storage.SchemaCache.invalidate/3` no longer leave stale entries
  on the nodes that did not run them. Values are never relayed.
  `Lotus.Source.reconcile/0` and `Lotus.Source.invalidate/1` relay on the
  `:sources` topic the same way, so a source added, edited or removed on
  one node starts or stops its processes everywhere. A host listens on
  its own topics for the state it keeps per node. The new deployment guide
  lists what is shared, what is per node and what is relayed.

- **Adapters can own supervised processes per source and per module.**
  `Lotus.Source.Adapter` gained four optional callbacks: `shared_children/0`
  for what an adapter needs once (a Finch instance), `source_children/2`
  for what it needs per source (a dynamic Ecto repo, a DBConnection or
  NimblePool pool), and `source_started/2` and `source_stopped/2` for
  adapters that add a source to shared infrastructure instead. `Lotus.Supervisor`
  now starts `Lotus.Source.Supervisor`, which runs those children and
  reconciles them against the resolver's `list_sources/0` at boot and
  whenever `Lotus.Source.reconcile/0` is called: new sources start, removed
  sources stop, edited sources restart, and the shared children of a module
  start with its first source and stop with its last. `suspend/1` and
  `resume/1` keep a listed source stopped, for idle policies.
  `Lotus.Source.Registry` names per-source processes through via tuples
  keyed by `{module, name}`, so no atom is created per source. The source
  adapters guide has a section on which pool fits which resource with
  worked examples for Finch, a dynamic Ecto repo and NimblePool. Adapters
  that implement none of the callbacks behave as before.

- **`Lotus.Source.Adapter.lexical_profile/1` gives the tokenizer profile of a source.**
  The base profile comes from the adapter's `query_language/1`, and the
  `dialect_spec` an adapter already declares in `editor_config/1` refines it,
  so the declaration that drives the editor's highlighter also drives
  server-side tokenization. Adapters without either get ANSI SQL, which is
  what every adapter got before. `Lotus.Query.Tokenizer` gained
  `variables/1`, `code/1`, `replace_variables/2` and
  `replace_first_variable/3` for passes that work on tokens.

- **`Lotus.Query.Tokenizer` splits a statement into template-level regions.**
  The template layer ran regex over raw statement text and could not tell
  code from a comment, a string literal or a quoted identifier, so a
  `{{var}}` inside a comment counted as a required variable and a `[[...]]`
  inside a literal lost its content. `Lotus.Query.Tokenizer.tokenize/2` takes
  the text and a `Lotus.Query.Tokenizer.Profile` and returns code, comment,
  string, identifier, variable and block tokens whose raw text concatenates
  back to the input. `Profile.for_language/1` gives the rules for
  `"sql"`, `"sql:postgres"`, `"sql:mysql"`, `"sql:sqlite"` and `"json:*"`, and
  `Profile.from_dialect_spec/2` refines a base profile with the `dialect_spec`
  an adapter already declares for the editor. This release only adds the
  module and moves the single-statement check onto it; the variable, optional
  clause, transformer and deny-list passes follow.

### Changed

- **SQL helpers moved out of the Ecto adapter's namespace.**
  `FilterInjector`, `SortInjector`, `Transformer`, `Identifier`, `Sanitizer`
  and `Validator` lived under `Lotus.Source.Adapters.Ecto.SQL` although none
  of them depends on Ecto. A SQL engine without an Ecto adapter, such as
  ClickHouse over HTTP, DuckDB, BigQuery or Trino, implements
  `Lotus.Source.Adapter` directly and had to reach into another adapter's
  tree to reuse them. They now live at `Lotus.SQL.*` with the same
  functions, next to `Lotus.Query.Tokenizer`, and the Ecto dialects call
  the new names. The old names remain as deprecated delegates.

- **Visibility rules are compiled once and checked against a matcher.**
  `Lotus.Runner` resolved the column policy of every result column by
  asking the resolver for the rules and walking them, regex rules
  included, and `Lotus.Preflight` and discovery did the same per relation.
  A 60-column result with a dozen rules was several hundred regex matches
  per query. `Lotus.Visibility.compile/2` now turns a rule set into a
  `Lotus.Visibility.Matcher`: exact names in sets, regex rules in a short
  ordered list, and the built-in denies of the source's adapter merged in.
  `Lotus.Visibility.matcher_for/2` returns the matcher for a source, and
  the runner, preflight and discovery ask for it once per result or per
  call. Every check in `Lotus.Visibility` accepts a matcher or a raw rule
  set in place of the source name. `Lotus.Config` compiles the static rules
  when it validates the configuration and `reload!/0` rebuilds them;
  `Lotus.Config.visibility_for_source_name/1` returns the compiled rules of
  a source. The `Lotus.Visibility.Resolver` behaviour gains an optional
  `matcher_for/2` callback so a resolver that stores rules can compile on
  write and hand back the compiled value; a resolver without it keeps
  working and is compiled once per result instead of once per column.
  Precedence and matching do not change. `bench/visibility_matcher.exs`
  measures the gain.

- **A query run resolves its data source once.**
  `Lotus.run_query/2` resolved the source in `Lotus.Storage.Query.compile/2`
  and again before execution, and the static resolver rebuilt the
  `%Lotus.Source.Adapter{}` each time, probing `can_handle?/1` over every
  registered adapter for entries that do not name theirs. The run now
  resolves once, checks the query language against the source, and passes
  the adapter to `compile/3` through the new `:adapter` option;
  `compile!/3` takes the same option. Core caches no adapter: a resolver
  that serves sources changed at runtime keeps its own registry, and the
  `Lotus.Source.Resolver` behaviour gains an optional `invalidate/1`
  callback that `Lotus.Source.invalidate/1` calls so such a resolver drops
  an entry after a source is edited, paused or removed. The static resolver
  and `Lotus.Source.resolve!/2` do not change for callers. A stored
  language that does not match the source is now reported before the
  statement is compiled.

- **The template passes read comments and quotes the way the engine does.**
  `Lotus.Variables`, `Lotus.Query.OptionalClause`, the Ecto SQL transformer,
  the Ecto deny list and variable binding ran regex over raw statement text.
  A `{{note}}` in a comment was a required variable, a `'[[text]]'` literal
  lost its content, a column named `"lock"` or a literal `'DELETE'` was
  rejected as a write, and a placeholder in a comment could be the one that
  got bound. All five now run on `Lotus.Query.Tokenizer` tokens under the
  source's lexical profile: placeholders and blocks count in code and string
  literals only, the deny list looks at code only, and binding skips
  comments and quoted identifiers. Nested `[[...]]` blocks resolve inner
  first, and the Postgres `INTERVAL` rewrite now matches a lowercase keyword.
  `Lotus.Variables.extract_names/2`, `neutralize/3`,
  `Lotus.Query.OptionalClause.process/3`, `strip_brackets/2`,
  `extract_optional_variable_names/2` and the transformer functions take an
  optional profile that defaults to ANSI SQL, so existing callers do not
  change. `Lotus.Variables.regex/0` stays but is documented as deprecated:
  the pipeline no longer uses it. Nothing that ran before stops running.

- **The single-statement check reads comments and quotes the way the engine does.**
  The Ecto adapter had one hand-written scanner for every dialect, so MySQL
  and SQLite got Postgres-style nested block comments that those engines do
  not have, and MySQL `#` comments, backtick identifiers and backslash-escaped
  quotes were not understood. The check now tokenizes with the dialect's
  profile. Postgres behaviour does not change. On MySQL and SQLite a block
  comment ends at the first `*/`, and on MySQL a `;` inside a `#` comment, a
  backtick identifier or after `\'` in a literal no longer rejects the
  statement.

### Deprecated

- **`Lotus.Preflight.Relations.put/1`, `get/0`, `take/0` and `clear/0`.**
  The four functions store a preflight outcome in the process dictionary.
  Since the outcome travels as a value through `Lotus.Runner`, the runner
  neither writes nor reads them, and process state is invisible to
  supervision, leaks across queries in a reused process and cannot cross a
  `Task` boundary. Middleware reads the outcome from the `:relations` key of
  the `:before_execute` and `:after_query` payloads, and any other caller
  gets it from `Lotus.Preflight.analyze/4`. Each function now carries
  `@deprecated`; all four are removed in v2.0.

- **`Lotus.Source.Adapters.Ecto.SQL.*` in favour of `Lotus.SQL.*`.** The six
  old modules delegate to the new ones and each function carries
  `@deprecated`, so a custom dialect that aliases the old names keeps
  compiling with a warning that names the replacement. The delegates are
  removed in v2.0; the upgrade guide for v2.0 lists the renames.

### Fixed

- **The read-only check reads only code.** The check ran its deny list
  (`INSERT`, `UPDATE`, `DELETE`, `DROP`, `CALL` and the others) over the
  whole statement, so a write keyword inside a string literal, a comment or
  a quoted identifier refused a read: `WHERE name = 'ai.call'`,
  `SELECT 'please delete me'` and `SELECT 1 -- delete` all failed with
  "Only read-only queries are allowed". The check now looks only at the code
  tokens of `Lotus.Query.Tokenizer`, under the source's lexical profile. A
  write keyword in code is still refused.

- **Lotus boots with the Cachex adapter, and tagged writes work under a
  router.** `Lotus.Supervisor` always started `Lotus.Cache.ETS`, whose
  tables carry the same names as the Cachex caches, so configuring
  `adapter: Lotus.Cache.Cachex` failed at boot with an `Eternal` already
  started error. ETS now starts only when no adapter is configured. Under
  `Cachex.Router.Ring`, the default, tag bookkeeping ran multi-key
  transactions that Cachex rejects as `:cross_slot` once keys hash to
  different nodes, and passed functions that ran on the node owning the
  key. `Lotus.Cache.Cachex` now keeps tag bookkeeping in a cache that is
  always local to the writing node, records each key once with its expiry,
  prunes expired keys, lets a tag's record expire with its longest-lived
  entry, drops the record when it is used, and deletes each tagged key
  with its own routed call. The ETS adapter's janitor now sweeps expired
  tag rows along with expired entries, so tag bookkeeping in both adapters
  stops growing for the life of the node. A cache map without an
  `:adapter` key no longer crashes `Lotus.Supervisor` at boot. `get/1` and `put/4` return a miss or an error instead of
  raising when a routed call fails. `cachex_opts` that leave out the
  router silently fell back to a node-local cache; the adapter docs now
  say so and show how to keep the ring.

- **Variable bindings resolve qualified, quoted and CTE names.**
  `Lotus.Storage.VariableResolver` guesses which column a `{{var}}` is
  compared against so `compile/2` can cast the value to the column type. It
  ran regex over lowercased raw text: `FROM public.users WHERE id = {{id}}`
  bound to a table named `public`, `FROM "Users" WHERE "Id" = {{id}}` found
  no table, a CTE name was looked up as a base table, and an alias could be
  read out of a string literal. It now scans tokenizer tokens under the
  source's lexical profile. A qualified table carries its `:schema`, which
  `compile/2` uses for the type lookup instead of the search path. Quoted
  identifiers keep their case and unquoted names fold to lowercase. A column
  of a CTE, of an alias of one, or of a subquery in `FROM` binds with
  `table: nil` and falls back to the declared type, and `compile/2` skips the
  schema lookup for such bindings. Each binding gained a `:schema` key.


## [1.1.0] - 2026-09-15

The dashboard features a UI needs to run cards the way core does, and the
middleware events a plug needs to see a run and a content change from start
to end. Filters can depend on one another, a date filter can hold a relative
date, and `Lotus.card_variables/4` gives a card runner the variables core
would give the card. A `:before_content_change` plug can refuse a write, a
`:before_execute` plug can hand `:assigns` to `:after_query`, and a run emits
telemetry. Every change is additive: no host code has to change.

### Added

- **`Lotus.card_variables/4` gives the query variables of a dashboard card.**
  The rule that turns filter values into the variables of a card was private
  to `Lotus.Dashboards`, so a UI that runs cards with its own executor had to
  copy it, and the copy could pass a relative date token or a full
  `"start,end"` range to a variable. `Lotus.Dashboards.card_variables/4` takes
  the mappings of a card, the filters, the filter values and a `:today` option,
  and returns the `:vars` that `run_dashboard_card/2` uses: it applies the
  `default_value` of each filter, resolves relative date tokens against
  `:today` and applies the `date_range_start` and `date_range_end` transforms.
  `run_dashboard/2` and `run_dashboard_card/2` now call it, so their results do
  not change. The mappings and filters can be structs or plain maps.

- **`:before_execute` hands `:assigns` to `:after_query`.** The runner kept
  only the verdict of a `:before_execute` plug and ignored the payload it
  continued with, so an `:after_query` plug that needed the same decision, such
  as the grants that restrict the columns of a result, had to make it again,
  and the two decisions could differ when policies reloaded between the hooks.
  `:before_execute` now starts with `assigns: %{}`, and `:after_query` receives
  the `:assigns` its plugs left, on a cache hit too. It is the only key Lotus
  reads back: a change to `:statement`, `:relations` or any other key is still
  ignored, and a value that is not a map arrives as `%{}`. On a miss,
  sanitization, preflight and `:before_execute` now run before the result cache
  is written, so the entry stores the result and the relations and never the
  assigns. `Lotus.Runner.before_execute/5` returns `{:ok, assigns}` in place of
  `:ok`, and `Lotus.Runner.execute_statement/3` returns the assigns with the
  result and the relations; both were unreleased.

- **Cascading dashboard filters.** Dashboard filters were independent, so a
  `city` dropdown could not show only the cities of the selected `country`. A
  filter now has an optional `source_query_id`, a saved query that gives its
  select options, and an optional `depends_on_filter_id`, another filter of
  the same dashboard whose value goes to the source query as the variable
  named after that filter's `name`. `Lotus.list_dashboard_filter_options/2`
  returns the options of any filter: one option for each row of its source
  query, with the first column as the value and the second as the label, or
  the static options under `"options"` in its `config`. When the other filter
  has no value, the result is empty and the query does not run. The filter
  changeset rejects a source query on a filter without the `:select` widget, a
  dependency with no source query and a dependency on the filter itself, and
  `Lotus.Dashboards` rejects a dependency on a filter of another dashboard and
  a dependency that makes a cycle. Deleting the source query or the other
  filter sets the field to `nil`. Postgres gets the columns from migration V6.
  An existing MySQL or SQLite install must add them by hand before it deploys
  this version; the SQL is in "Database Migration" in the dashboards guide.

- **Relative date tokens in dashboard filters.** A dashboard filter value had
  to be a concrete date, so a default such as "the last 30 days" went out of
  date. A `:date_range` filter now accepts `today`, `yesterday`,
  `last_7_days`, `last_30_days`, `last_90_days`, `this_week`, `this_month`,
  `this_quarter`, `this_year`, `last_week`, `last_month`, `last_quarter` and
  `last_year` as its `default_value` or in `:filter_values`, and a `:date`
  filter accepts `today` and `yesterday`. `Lotus.Dashboards` resolves the
  token to concrete dates in UTC each time a card runs, before the mapping
  transform, so `date_range_start` and `date_range_end` split the resolved
  range. All cards of one `run_dashboard/2` call use the same day. The week,
  month, quarter and year tokens cover the full calendar period, weeks start
  on Monday, and the `last_N_days` tokens include today. A value of a `:text`,
  `:number` or `:select` filter does not change. The `DashboardFilter`
  changeset now rejects a range token as the `default_value` of a `:date`
  filter. `Lotus.Dashboards.DateToken` resolves tokens, and
  `Lotus.list_relative_date_tokens/0` lists them.

- **`Lotus.Visibility.Mask.apply/2` and the `keep_domain` option for partial
  masks.** The runner applied column mask strategies with private functions,
  so a middleware plug that masked result values had to copy them, and the
  copies could drift. `Lotus.Visibility.Mask.apply/2` applies one strategy to
  one value, and the runner now calls it, so the output of every existing
  strategy does not change. `{:partial, keep_domain: true}` keeps `@` and the
  domain after the last `@` of a value and applies `keep_first`, `keep_last`
  and `replacement` to the local part only. A value with no `@` is masked
  completely.

- **`:before_content_change` and `:after_content_change` middleware events.**
  Creating, updating or deleting a query, a visualization, a dashboard, a
  card, a filter or a filter mapping wrote straight to the repo, so a host
  could not refuse a change from a plug or record one for a version history
  or an audit log. Every mutation function now takes `opts` with a
  `:context`, as `Lotus.run_query/2` does; the existing arities keep working.
  `:before_content_change` fires before the write with `:op`, `:resource`,
  `:record`, `:changeset` and `:context`, and a halt makes the function
  return `{:error, {:halted, reason}}`. `:after_content_change` fires after
  the write with the written `:record` and its `:changes`, each changed field
  with its written value; it cannot stop the write, and a plug that fails
  there is logged. An update that changes nothing fires no
  `:after_content_change`. Enabling and disabling public sharing fire
  `:enable_sharing` and `:disable_sharing`. `Lotus.reorder_dashboard_cards/3`
  fires an `:update` for each card it moves, runs every before event first and
  writes the positions in one transaction, so a refusal on one card moves
  none. A delete fires no event for the content it removes with the record:
  the cards, filters and filter mappings of a dashboard, the filter mappings
  of a card or filter, the visualizations of a query and the `query_id` of
  cards that showed it. `[:lotus, :content, :change, :start | :stop |
  :exception]` telemetry brackets every content change, a refusal included.

- **`:before_execute` middleware event.** A plug that must authorise a
  statement against the tables it touches had no way to learn them:
  `:before_query` runs before the statement is analysed, on purpose, so a
  rewriting plug can still change what gets analysed. The new event fires
  after sanitization and preflight pass and before the statement executes,
  and its payload carries `:relations` — the `{schema, table}` pairs preflight
  proved the statement touches — alongside `:statement`, `:source`,
  `:origin`, `:context` and `:vars`. A halt returns `{:error, reason}` to the
  caller, as the other events do. `:relations` is a list when preflight
  proved the set — an empty list means the statement touches no relation —
  and a tuple when nothing is known: `{:unrestricted, reason}` when the
  adapter cannot name the relations a statement touches, `{:skipped, reason}`
  when the adapter does not preflight the statement. A plug that gates on the
  list matches `when is_list/1` and refuses any tuple. The event fires on a
  result served from the result cache too: the relations are stored with the
  result, so a plug that authorizes a statement against its tables is not
  skipped once the cache is warm.

- **`[:lotus, :run, :start | :stop | :exception]` telemetry.** The query
  events cover only the execute step, so a result served from the cache and a
  run a plug halted before execution emitted nothing — an audit consumer
  could see neither a cache-served read nor a refusal unless it was the plug
  that refused. The run events bracket the whole run, from `:before_query` to
  `:after_query`, on every path. `:stop` carries the statement that ran, the
  result, the relations and the origin (`:executed` or `:cached`);
  `:exception` carries the phase that failed and the reason. All three carry
  the caller's `:context` and `:vars`.

- **`Lotus.Runner.run/4`** composes the phases of a run around an execute
  step, so the cached and the uncached paths share one phase order, one set of
  payloads and one telemetry span. **`Lotus.Preflight.analyze/4`** returns
  what preflight learned as a value — the relations, or why they are unknown
  — and the runner carries it down the pipeline; nothing crosses a phase
  through the process dictionary any more.

### Changed

- **`:after_query` carries `:relations` and `:origin`.** The same relations
  `:before_execute` received, and whether the result was executed or served
  from the cache. A plug that shapes a result by table no longer needs a
  second analysis or a hand-off from an earlier hook. `:before_execute`
  carries `:origin` too. `Lotus.Runner.before_execute/5` takes the origin and
  `after_query/3` takes the outcome map; both were unreleased.

### Fixed

- **The exact-count run now runs as the caller.** `window: [count: :exact]`
  runs a second statement to compute `meta.total_count`, and that run dropped
  the caller's options: preflight ran with no `:scope`, so a scoped table deny
  that blocked the page did not apply to the count beside it, and middleware
  saw `context: nil` and `vars: %{}`, so an audit plug recorded the count with
  no caller and a plug that halts without a caller silently turned the total
  into `nil`. The count run now carries `:context`, `:scope`, `:vars` and the
  read-only setting. It fires `:before_execute`, as it touches the same tables
  as the page, but not `:before_query` — it is derived from the statement that
  hook already returned, so a rewriting plug would apply twice — and not
  `:after_query`, because it has no result the caller reads. A halt on the
  count run still leaves `meta.total_count` as `nil` with the page intact.

- **Middleware is no longer skipped on a result cache hit.** The query events
  ran inside the cache callback, so a plug saw only the call that filled the
  cache: a `:before_query` plug that halts for one user let the same statement
  through for the next one while the entry was warm, and an audit plug on
  `:after_query` recorded one execution in place of many. `:context` is not part
  of the cache key, so two callers with different contexts and the same scope
  shared one entry. All three query events now fire on a hit. Only the execution
  is cached, and it is stored together with the relations preflight found, so
  `:before_execute` gates on those relations whether the rows came from the
  source or from the store. What `:after_query` returns is not written back; a
  halt there withholds the result from that caller.

  `Lotus.Runner` exposes the pipeline as `before_query/3`, `before_execute/4`,
  `execute_statement/3` and `after_query/4`; `run_statement/3` composes them and
  behaves as before, except that `[:lotus, :query, *]` telemetry now brackets the
  execution phase alone, so a middleware halt emits no query events. Result cache
  entries carry the relations, so entries written by an earlier version are
  replaced the first time each key is read.

- **A `:before_query` plug now sees the query the caller wrote, not a `LIMIT`
  wrapper around it, and what it returns is what gets paginated, keyed and
  counted.** Pagination ran before the event, so a plug adding a tenant predicate
  to a windowed query was handed the wrapper, and `meta.total_count` counted the
  rows of the statement the plug had replaced. The bound parameters were captured
  before the event as well, so a plug that filters through a parameter rather
  than through the statement text did not change the cache key at all and two
  callers shared one entry.

- **A failed statement no longer hands its tables to the next statement in
  the same process.** Preflight records the relations it authorised in the
  process dictionary, and `Lotus.Runner` consumed them only on the success
  path. A statement that passed preflight and then failed during execution
  left its relations behind, and a later statement that skips preflight
  (`EXPLAIN`, `SHOW`, `PRAGMA`) resolved its column policies against the
  failed statement's tables — masking a column no rule covers, or returning
  one a rule masks. A long-lived process, such as a LiveView session, carried
  the stale value for every query that followed. `run_statement/3` now clears
  the relations on every exit, raises included.

- **Lotus compiles without an `Exqlite.Error is undefined` warning in projects
  that do not use `ecto_sqlite3`.** The SQLite dialect rescued
  `Exqlite.Error` by name, which made a compile-time reference to an optional
  dependency. The dialect now matches the error struct by an atom that makes no
  compile-time reference. SQLite behavior does not change.

## [1.0.0] - 2026-09-12

> **v1.0 is a large rewrite and not a drop-in upgrade from the v0.16.x
> line.** The motivating goal was to stop assuming every data source is
> SQL-on-Ecto: Lotus now wraps every source behind a uniform
> `Lotus.Source.Adapter` contract, threads an opaque `%Statement{}` through
> the pipeline (SQL text for Ecto, JSON / DSL / AST for everything else),
> lets each adapter own its own variable substitution, visibility
> extraction, and AI context, and renames the public surface away from
> `*_repo*` language to reflect that sources are no longer just repos.
> Configuration keys, middleware and telemetry payload shapes, DB column
> names, cache tags, and a chunk of the public API all moved. There is
> no `@deprecated` compatibility layer — pre-v1 apps must port deliberately.
> See the [Upgrading to v1.0](guides/upgrading-to-v1.md) guide for the
> step-by-step migration.

### Breaking Changes

#### Adapter contract

- **Pluggable adapter architecture** — `Lotus.Source.Adapter` is the new
  universal behaviour + struct wrapping every data source. `Lotus.Source`
  is a public facade (not a behaviour) with `resolve!/2`, `list_sources/0`,
  `get_source!/1`, `default_source/0`, `source_type/1`,
  `supports_feature?/2`, `hierarchy_label/1`, `example_query/3`,
  `query_language/1`, `limit_query/3` (`%Statement{}` in, `%Statement{}`
  out, optional with a passthrough default),
  `supported_filter_operators/1`,
  `prepare_for_analysis/2`, `name_from_module!/1`. SQL-specific
  callbacks moved to `Lotus.Source.Adapters.Ecto.Dialect`. The
  `Lotus.Sources` module and all `Lotus.Sources.*` dialect modules
  (`Postgres`, `MySQL`, `SQLite3`, `Default`) were deleted. Ecto-backed
  adapters use `use Lotus.Source.Adapters.Ecto, dialect: MyDialect`;
  per-dialect adapters (`Lotus.Source.Adapters.Postgres`, `MySQL`,
  `SQLite3`) are built with the same macro. Registration uses optional
  `can_handle?/1` + `wrap/2` callbacks driven by a new
  `:source_adapters` config list. Host applications implementing
  `@behaviour Lotus.Source` with a custom module will fail to compile
  and must port (#193).

- **`%Lotus.Query.Statement{}` is the pipeline carrier.** Pipeline
  callbacks (`apply_filters/3`, `apply_sorts/3`, `apply_pagination/3`,
  `transform_bound_query/3`, `transform_statement/2`) take and return
  a `%Statement{}` with `:adapter` (module), `:body` (adapter-opaque
  `term()`), `:params`, and `:meta`. Non-SQL adapters carry native
  payloads (JSON maps, DSL ASTs) in `:body` without serializing to
  strings. Constructor: `Lotus.Query.Statement.new(body, params \\ [])`.
  `Lotus.Runner.run_statement/3` takes
  `(%Adapter{}, %Statement{}, opts)`. `Lotus.Preflight.authorize/4`
  takes `(%Adapter{}, %Statement{}, search_path, scope)`. The
  `:sql`/`:params` tuple shape is gone from the pipeline.

- **Pagination count queries moved into `statement.meta[:count_spec]`.**
  `apply_pagination/3` returns a single `%Statement{}` whose `:meta`
  carries the optional count spec instead of the old third tuple element.

- **Two pagination count strategies for `count: :exact`.** Adapters pick
  how they surface the pre-pagination total. **Strategy A — inline
  count:** `execute_query/4` returns the total via a new optional
  `:total_count` key in its result map, for engines where the count
  comes back as a side-effect of the main query (Elasticsearch's
  `track_total_hits: true`, MongoDB's `$facet`). `apply_pagination/3`
  does not set `:count_spec` in this mode. **Strategy B — separate count
  query:** `apply_pagination/3` places a `count_spec` in
  `statement.meta[:count_spec]` and Lotus core runs it through the same
  adapter (standard for SQL). Precedence: if both channels are present,
  the inline count wins and `count_spec` is not run. `Result.meta.total_mode`
  now reflects what the caller requested (`:exact` | `:none`), not how
  the adapter chose to fulfil it — so an adapter that cannot produce a
  total still reports `:exact` honestly with `total_count: nil`.
  `execute_query/4` typespec widened to include
  `optional(:total_count) => non_neg_integer() | nil`; existing adapters
  that omit the key are unaffected.

- **Variable substitution is adapter-owned.** Two universal callbacks —
  `substitute_variable/5` and `substitute_list_variable/5` — let each
  adapter pick its substitution strategy. SQL-prepared adapters add a
  placeholder (`$1`, `?`, ...) to `statement.body` and push the value
  into `statement.params`. JSON / DSL adapters (Elasticsearch, Mongo)
  inline the value as a properly-escaped literal — they are the
  injection boundary and must escape through the language's native
  encoder. Adapters with no `{{var}}` mental model return
  `{:error, :unsupported}`. `Lotus.Storage.Query.compile/2` is now
  adapter-agnostic — it threads a `%Statement{}` through a reduce loop
  and delegates to `Adapter.substitute_variable/5`, never touching
  placeholders or param arrays directly. Removed: `FilterInjector.quote_value/1`
  (values are now parameterized). Removed from the universal behaviour:
  `param_placeholder/4` and `limit_offset_placeholders/3` — these were
  SQL-prepared-statement primitives and now live on
  `Lotus.Source.Adapters.Ecto.Dialect` as Ecto-internal.

- **Visibility preflight returns
  `{:ok, MapSet} | {:error, reason} | {:unrestricted, reason}`.**
  `extract_accessed_resources/2` signals `{:unrestricted, reason}` when
  visibility cannot be enforced at the adapter layer (e.g.
  Elasticsearch's index-level access control). `Lotus.Preflight` gates
  these statements behind the new `:allow_unrestricted_resources`
  config (global + per-source). Opted-in sources pass; unopted sources
  get an actionable error instructing the operator how to opt in.
  Preflight no longer sniffs SQL prefixes — a new `needs_preflight?/2`
  adapter callback controls the skip path (built-in Ecto adapter
  retains the `EXPLAIN` / `SHOW` / `PRAGMA` heuristic internally).

- **Callback renames — introspection "schema" double meaning.** The
  word "schema" meant two things (namespace vs. column definitions).
  Hard renames, no aliases: `get_table_schema/3` → `describe_table/3`,
  `resolve_table_schema/3` → `resolve_table_namespace/3`,
  `explain_plan/4` → `query_plan/3` (now takes `(state, %Statement{},
  opts)`; return widened to `{:ok, String.t() | nil} | {:error, term()}`
  so non-SQL engines can return `{:ok, nil}` without surfacing an
  error). Renames apply to
  `Lotus.Source.Adapter`, `Lotus.Source.Adapters.Ecto.Dialect`, all
  four built-in Ecto dialect impls, and the middle-layer
  `Lotus.Schema.get_table_schema/3`. `list_schemas/1` and
  `list_tables/3` are **unchanged** — "schemas" as namespaces is widely
  understood adapter terminology and doesn't carry the column
  double-meaning.

- **Callback signatures take `state` as the first argument** for
  SQL-generation (`quote_identifier/2`, `query_plan/3`) and
  error-handling (`format_error/2`) callbacks.

- **`execute_query/4` typespec widened** — `sql :: String.t()` →
  `sql :: term()`. This is the driver boundary; adapters receive the
  adapter-native statement payload. Dialyzer builds that pattern-matched
  the old `String.t()` spec should relax.

- **New universal callbacks** for feature-driven non-SQL parity:
  `validate_statement/3` (SQL: EXPLAIN; ES: `_validate`; default `:ok`
  trust-on-execute), `parse_qualified_name/2` (returns an ordered
  hierarchy list), `validate_identifier/3` (per-kind identifier grammar),
  `supported_filter_operators/1` (adapter declares which filter
  operators its `apply_filters/3` handles — core raises
  `Lotus.UnsupportedOperatorError` on mismatch, no silent degradation).
  Filter/sort column names are validated via `validate_identifier/3`
  before dispatch — unsafe identifiers raise `ArgumentError`.

- **New `ai_context/1` + `prepare_for_analysis/2` callbacks.**
  `ai_context/1` returns `{:ok, map}` with `:language` (must match
  `^[a-z0-9]+:[a-z0-9_-]+$`), `:example_query` (≤ 2 KB),
  `:syntax_notes` (≤ 1 KB), `:error_patterns` (≤ 20 entries of
  `%{pattern: Regex.t(), hint: binary}`), and optional
  `:capabilities` (`%{generation, optimization, explanation}` — each
  `true | {false, reason}`). Returning `{:error, _}` opts the source
  out of AI entirely. Size limits and language-regex enforced at the
  dispatch layer with one-time `Logger.warning/1` per adapter.

- **AI trust boundary.** The new `:trusted_source_adapters` config
  allowlists adapter modules whose `ai_context/1` free-form fields
  (and capability reasons) flow unchanged into the LLM prompt. Built-in
  `Lotus.Source.Adapters.Ecto` + its per-dialect wrappers are always
  trusted. Untrusted adapters supply only `:language`; free-form fields
  are stripped and capability reasons are replaced with a generic
  fallback to bound prompt-injection blast radius.

#### Configuration

- **Renamed config keys** — all hard renames, no alias. Validation fails
  outright on the old names (no `normalize_deprecated_keys/1`):
  - `:ecto_repo` → `:storage_repo` (accessor `Lotus.repo/0` unchanged)
  - `:data_repos` → `:data_sources` (widened to
    `{:map, :string, {:or, [:atom, :map]}}` so non-Ecto adapters can
    pass config maps, e.g.
    `%{adapter: :elasticsearch, url: "http://..."}`)
  - `:default_repo` → `:default_source`

- **New config keys:** `:source_adapters`, `:trusted_source_adapters`,
  `:allow_unrestricted_resources`, `:source_resolver` (default
  `Lotus.Source.Resolvers.Static`), `:visibility_resolver` (default
  `Lotus.Visibility.Resolvers.Static`).

- **`Lotus.Config.get_data_source!/1` return type widened** from
  `module()` to `module() | map()` (and `data_sources/0` likewise).
  Code that unconditionally pattern-matched the return as a module
  atom — e.g. `repo = Config.get_data_source!(name); repo.query!(...)`
  — may now receive a map. Dialyzer will flag these call sites; runtime
  behaviour is preserved for the Ecto path.

#### Public API

- **Renamed / removed functions** (no aliases):
  - `Lotus.run_sql/3` → `Lotus.run_statement/3`
  - `Lotus.Runner.run_sql/4` → `Lotus.Runner.run_statement/3` (now
    takes `%Adapter{}` + `%Statement{}`; `sql`/`params` replaced)
  - `Lotus.get_table_schema/3` → `Lotus.describe_table/3`
  - `Lotus.Schema.get_table_schema/3` → `Lotus.Schema.describe_table/3`
  - Removed: `Lotus.data_repos/0`, `get_data_repo!/1`,
    `list_data_repo_names/0`, `default_data_repo/0` — use
    `Lotus.Source.list_sources/0`, `get_source!/1`,
    `Lotus.list_data_source_names/0`, `Lotus.Source.default_source/0`.
  - Removed: `Lotus.Config.data_repos/0`, `get_data_repo!/1`,
    `list_data_repo_names/0`, `default_data_repo/0`,
    `rules_for_repo_name/1`, `schema_rules_for_repo_name/1`,
    `column_rules_for_repo_name/1` — use the `*_source*` variants.
  - Removed: `Lotus.Source` deprecated dispatch functions
    (`execute_in_transaction`, `set_statement_timeout`,
    `set_search_path`, `list_schemas`, `list_tables`,
    `explain_plan`, `quote_identifier`, `param_placeholder`,
    `limit_offset_placeholders`, `apply_filters`, `apply_sorts`,
    `format_error`, `builtin_denies`, `builtin_schema_denies`,
    `default_schemas`). Use `Lotus.Source.Adapter` dispatch
    helpers instead.
  - Removed: `Lotus.Storage.TypeMapper` — type mapping now happens via
    dialect `db_type_to_lotus_type/1` callbacks.

- **`Lotus.Storage.Query.to_sql_params/2` renamed to `compile/2`** and now
  returns `{:ok, %Lotus.Query.Statement{}} | {:error, reason}` instead of a
  bare `{sql, params}` tuple. `compile!/2` is the raising variant and returns
  the `%Statement{}` directly (#163).

- **`@type repo` in `Lotus.Source`** renamed to `@type source_module`.

#### Storage

- **DB column `data_repo` → `data_source`** in `lotus_queries`. New
  installs get the updated column name directly from the migration
  chain. Upgrading Postgres installs get a conditional
  `ALTER TABLE ... RENAME COLUMN` via
  `Lotus.Migrations.Postgres.V4` — run `mix ecto.migrate` after
  upgrading. **MySQL / SQLite users must run the rename manually**
  (`ALTER TABLE lotus_queries RENAME COLUMN data_repo TO data_source`)
  before starting app code against the new schema.
  `Lotus.Storage.Query.data_repo` field renamed (Elixir side) and the
  `source: :data_repo` shim removed.

- **New `query_language` column on `lotus_queries`** (nullable, 32
  characters). Records the `family:dialect` identifier — `sql:postgres`,
  `json:elasticsearch` — that a saved query was written for, exposed as
  `Lotus.Storage.Query.query_language`. `NULL` means "derive it from the
  source's adapter", which is how every pre-existing row behaves, so
  there is no backfill. Postgres installs get it from
  `Lotus.Migrations.Postgres.V5` via `mix ecto.migrate`; **MySQL and
  SQLite users must add it manually** (`ALTER TABLE lotus_queries ADD
  COLUMN query_language VARCHAR(32)` / `... TEXT`) alongside the
  `data_source` rename above.

- **`Lotus.run_query/2` refuses a language mismatch.** When a saved
  query's `query_language` differs from the resolved source's, execution
  returns `{:error, msg}` naming both languages and the source, instead
  of passing the statement to an engine that cannot parse it. The
  comparison is exact, not family-level: `sql:postgres` and
  `sql:clickhouse` share a family but are not interchangeable, and
  repointing a source between them is the case this catches. Queries with
  no recorded language run anywhere.

- **`Lotus.Storage.TypeCaster` `column_info` map** now uses `:adapter`
  (an `%Adapter{}` struct) instead of `:source_module` (a module atom)
  for dialect-aware type mapping. Callers that build `column_info`
  maps — e.g. custom `TypeHandler` users — must pass the resolved
  adapter struct.

#### Cache

- **Cache tag prefix renamed** — `"repo:<name>"` → `"source:<name>"`.
  Pre-v1 cached entries (discovery + result) won't be found after
  upgrade; stale entries miss and re-seed on the next read (not a
  correctness issue). Middleware and custom `Lotus.Cache.KeyBuilder`
  implementations that tag cache entries must update their prefix.

- **`Lotus.Cache.KeyBuilder` is now a behaviour.** `discovery_key/2`
  + `result_key/4` callbacks plus a public `scope_digest/1` utility.
  Configure via `cache: %{key_builder: MyApp.KeyBuilder}`. Default
  implementation (`Lotus.Cache.KeyBuilder.Default`) preserves existing
  key generation logic (#195).

- **Scope-aware result cache keys.** `result_key/4` accepts an optional
  `scope` parameter (default `nil`). When non-nil, the scope digest is
  appended to the result cache key and a `"scope:<digest>"` tag is added
  to the cache entry. `Lotus.invalidate_scope/1` clears both discovery
  and result cache entries for the given scope (#196).

- **Optional `table_stats/3` callback.** `Lotus.get_table_stats/3` asks the
  adapter first and only falls back to `SELECT COUNT(*)` when the adapter
  does not implement it. Non-SQL sources can now answer with their engine's
  own statistics, and may return keys beyond `:row_count`; the return type
  widened from `%{row_count: non_neg_integer()}` to `map()`.

- **`Lotus.run_statement/3` and the shared `opts` type are honest.** The
  spec claimed `binary()` statements while non-SQL adapters take any term;
  it now uses `Lotus.Query.Statement.body/0` and `params/0`. The `opts`
  type gained `:scope` and `:sorts`, which the code already read but never
  declared, and `:repo` accepts a module as well as a name.

- **The SQL-shaped callbacks became optional, with defaults.**
  `list_schemas/1`, `resolve_table_namespace/3`, `default_schemas/1`,
  `builtin_schema_denies/1`, `quote_identifier/2`, `apply_filters/3`,
  `apply_sorts/3`, `query_plan/3`, `supports_feature?/2`,
  `db_type_to_lotus_type/2` and `editor_config/1` all have safe defaults
  now, so a non-SQL adapter implements the ten callbacks it actually
  needs instead of thirty, most of them stubs. Existing adapters are
  unaffected — an implemented callback is still used.

- **`%{adapter: MyAdapter, ...}` is the canonical data source entry.**
  The named module is used directly, with no `can_handle?/1` probing. When
  two adapters both claim a non-canonical entry, resolution now raises and
  names them instead of silently picking whichever came first.

- **An unresolvable data source is an error, not the default source.** A
  typo in a saved query's `data_source`, or a source dropped from config,
  used to fall through and run the query against the default database.
  `Lotus.Source.resolve!/2` raises and the resolver returns
  `{:error, :not_found}`. Only a caller that names no source at all gets
  the default.

- **`%Lotus.Query.Statement{}` params may be a map.** Positional binds stay
  a list; engines with named binds carry `%{"since" => ~D[2026-01-01]}`
  rather than inventing an order.

- **`t:Lotus.Source.Adapter.feature/0` documents the feature atoms** that
  `supports_feature?/2` is asked about: `:schema_hierarchy`,
  `:search_path`, `:arrays`, `:json` and `:make_interval`.

- **`Lotus.Source.Adapters.Ecto.Dialect` is public.** It was
  `@moduledoc false` while the adapter guide told external libraries to
  implement it; it now carries documentation and ships in the generated
  docs. `set_statement_timeout/2` and `set_search_path/2` moved to
  `@optional_callbacks` — engines with no session timeout or search path
  drop their no-op clauses.

#### Middleware and telemetry

- **Payload key `:repo` → `:source`** across every middleware event
  (`:before_query`, `:after_query`, `:after_list_schemas`,
  `:after_list_tables`, `:after_describe_table`, `:after_list_relations`,
  `:after_discover`). The duplicate `:repo_name` key was removed from
  discovery event payloads. Modules that pattern-match on `%{repo: _}`
  or `%{repo_name: _}` must update.

- **Event `:after_get_table_schema` renamed** to `:after_describe_table`
  — aligns with the `describe_table/3` callback rename.

- **`:before_query` / `:after_query` carry `:statement`** (a
  `%Lotus.Query.Statement{}`) instead of separate `:sql` / `:params`
  keys. Extract via `statement.body` / `statement.params`.

- **`:before_query` plugs can rewrite the statement.** Returning
  `{:cont, %{payload | statement: rewritten}}` now changes what executes;
  the runner used to discard the returned payload. This is what row-level
  security and tenant predicates need. `:before_query` consequently runs
  *before* statement sanitization and preflight, so the rewritten
  statement is the one checked — a plug cannot rewrite its way onto a
  denied table. Plugs that return the payload untouched are unaffected.

- **Telemetry `[:lotus, :query, :start | :stop | :exception]` metadata
  carries `:source` and `:statement`.** The source name moved from
  `:repo` to `:source`, matching the middleware payloads; handlers that
  indexed on `:repo`, `:sql` or `:params` must switch. `:context` is
  also present (caller-supplied opaque value, threaded from the
  `run_query/2` + `run_statement/3` options, #175).

- **The AI layer carries the caller's actor.** `Lotus.AI.generate_query/1`,
  `generate_query_with_context/1`, `explain_query/1` and
  `suggest_optimizations/1` accept `:context` and `:scope`, and thread them
  into every query and introspection call the AI makes.
  `Lotus.AI.Tool.from_action/2` gained a `:context` option, which becomes
  the second argument to the action's `run/2`; `Lotus.AI.Action.actor_opts/1`
  turns it back into the `:context` / `:scope` options the `Lotus` functions
  take. Previously every AI-initiated action reached middleware and the
  visibility resolver with no actor, so the AI could see more than the user
  it was acting for. Custom actions that ignore their `context` argument are
  unaffected.

- **AI map keys renamed from SQL-specific names.**
  `Lotus.AI.generate_query/1` and `generate_query_with_context/1` return
  `:statement` instead of `:sql`; `Lotus.AI.explain_query/1` takes
  `:statement` instead of `:sql`; `Lotus.AI.Conversation` messages carry
  `:statement`; `Lotus.AI.ErrorDetector.analyze_error/4` returns
  `:failed_statement`. The values are unchanged — only the key names,
  which described SQL on a surface that is no longer SQL-only.

#### Visibility

- **Scoped visibility is enforced at execution, not only in the explorer.**
  `Lotus.Preflight.authorize/4` takes the caller's `:scope` and passes it to
  the visibility resolver, and the runner threads `:scope` from
  `Lotus.run_query/2` and `Lotus.run_statement/3` into both preflight and
  column policies. Previously a resolver that denied a table for one tenant
  hid it from the schema browser while a query against it still returned
  rows. Resolvers that ignore scope (including the shipped
  `Lotus.Visibility.Resolvers.Static`) behave exactly as before.

- **`Lotus.Visibility.Resolver` callbacks gained a `scope` argument:**
  `schema_rules_for/2`, `table_rules_for/2`, `column_rules_for/2`.
  Existing custom resolvers must accept (and may ignore) the argument.
  The shipped `Lotus.Visibility.Resolvers.Static` ignores scope, so
  static-config users are unaffected.

#### AI

- **Prompts compose from `ai_context` — hardcoded dialect branches
  gone.** `Lotus.AI.Prompts.QueryGeneration` and
  `Lotus.AI.Prompts.Optimization` dropped their
  `database_specific_notes(:postgres | :mysql | :sqlite)` switch. The
  prompts assemble in a fixed order: core role + read-only / workflow
  instructions + Lotus template DSL rules (`{{var}}`, `[[...]]`, list
  expansion — language-agnostic, emitted via `lotus_template_notes/0`)
  + adapter `syntax_notes` (filtered to a generic fallback for
  untrusted adapters) + adapter `example_query` + response-contract
  examples. Core content precedes adapter content so an untrusted
  adapter can't override the Lotus DSL rules via later text.

- **Module renames** (no aliases; internal but any host reaching into
  them must update):
  - `Lotus.AI.SQLGenerator` → `Lotus.AI.QueryGenerator`
  - `Lotus.AI.Prompts.SQLGeneration` → `Lotus.AI.Prompts.QueryGeneration`
  - `Lotus.AI.Actions.GetTableSchema` → `Lotus.AI.Actions.DescribeTable`
    (LLM-visible tool name changed from `"get_table_schema"` to
    `"describe_table"`).
  - `Lotus.AI.Actions.ExecuteSQL` → `Lotus.AI.Actions.ExecuteStatement`
    (tool name `"execute_sql"` → `"execute_statement"`).
  - `Lotus.AI.Actions.ValidateSQL` → `Lotus.AI.Actions.ValidateStatement`
    (tool name `"validate_sql"` → `"validate_statement"`).
  - `Lotus.AI.QueryGenerator.generate_sql/2` →
    `generate_statement/2`; its `sql_response` type →
    `statement_response`.
  - `Lotus.AI.Prompts.QueryGeneration.extract_sql/1` →
    `extract_statement/1`.

- **`:sql` keys renamed to `:statement`** across the AI surface, finishing
  the v1 move away from assuming every source is SQL:
  - The `execute_statement` and `validate_statement` tool parameter the LLM
    fills is now `statement`, not `sql`.
  - `ExecuteStatement`'s result map carries `:statement` instead of `:sql`.
  - `QueryGeneration.extract_response/1` returns
    `%{statement: ..., variables: ...}` instead of `%{sql: ...}`.
  - `Lotus.AI.explain_query/1` documents its required option as
    `:statement`, which is what the code has always read — the `:sql` in the
    docs was wrong. Likewise `Lotus.AI.generate_query/1`'s result key is
    `:statement`, not the `result.sql` the docs showed.

- **Prompt content moved from core to adapters.** Core's generation
  prompt no longer ships SQL-specific guidance ("use JOINs for
  multi-table queries", "add LIMIT for safety", "never generate INSERT,
  UPDATE, DELETE, DROP, CREATE, ALTER, TRUNCATE") to every source,
  including non-SQL ones whose write paths those keywords do not name.
  Core now owns prompt structure — the workflow, the tool list, the
  `UNABLE_TO_GENERATE` protocol, the fence — and adapters own content
  about their own language. This follows the enforcement:
  `sanitize_query/3` is already an adapter callback, so the adapter
  decides what counts as a write.

- **`ai_context/1` gains two optional keys**, both capped at 1024 bytes
  and both stripped for adapters outside `:trusted_source_adapters`:
  - `:generation_notes` — how to shape a good query for this source.
  - `:read_only_notes` — which operations this source treats as writes.

  Adapter notes render **in place of** core's defaults, not appended
  after them. When a field is absent or stripped, core falls back to its
  own generic text and never to an empty string — an empty
  `:read_only_notes` would otherwise leave the prompt with no read-only
  instruction at all.

- **The statement fence is labelled with the adapter's language family**
  (`sql` for `sql:postgres`, `json` for `json:elasticsearch`) instead of
  always `sql`. The extractor accepts any label, so a new family needs no
  change in core. The label is taken only from the sanitized
  `ai_context.language` and is re-validated before interpolation.

- **`Lotus.AI.suggest_optimizations/1` and
  `Lotus.AI.QueryOptimizer.suggest_optimizations/2` take `:statement`
  instead of `:sql`.** The `:statement` option accepts a
  `%Lotus.Query.Statement{}`. Drops the `:params` and SQL-string
  inputs — callers wrap their SQL via `Lotus.Query.Statement.new/2`.

- **AI functions return
  `{:error, {:ai_feature_unsupported, feature, reason}}`** when a
  capability is disabled. `Lotus.AI.generate_query/1`,
  `generate_query_with_context/1`, `suggest_optimizations/1`, and
  `explain_query/1` check `ai_context.capabilities` before invoking the
  model. Sources declaring `optimization: {false, reason}` now fail
  fast at the AI entry point rather than surfacing a downstream error.

- **Optimization suggestion type enum changed.** `@valid_types` in
  `Lotus.AI.Prompts.Optimization` changed from
  `~w(index rewrite schema configuration)` to
  `~w(index rewrite structure configuration)`. LLM output contract
  changed — JSON responses emitting `{"type": "schema", ...}` are
  invalid. Host UIs rendering suggestion-type labels must add a
  `"structure"` case.

- **`Lotus.AI.Conversation.schema_context` struct field →
  `source_context`.** Accessor `update_schema_context/2` renamed to
  `update_source_context/2`. Host code reaching into
  `conversation.schema_context` must migrate.

- **`schema_context` parameter → `source_context`** in
  `Lotus.AI.ErrorDetector.analyze_error/4` + `suggest_fixes/4`,
  `Lotus.AI.Prompts.Explanation.user_prompt/2` + `fragment_prompt/3`,
  and `Lotus.AI.Prompts.Optimization.user_prompt/3`. Rendered prompt
  section heading `"## Schema Context"` → `"## Source Context"`.

- **`Lotus.AI.ErrorDetector.analyze_error/4`** gained an optional 4th
  `ai_context` argument. When present, adapter `:error_patterns` are
  matched against the error message and each matching pattern's
  `:hint` is prepended to the suggestions list. Untrusted adapters have
  their patterns stripped upstream to `[]`.

- **AI actions dispatch through the adapter contract.**
  `Lotus.AI.Actions.ValidateSQL` calls `Adapter.validate_statement/3`;
  `Lotus.AI.Actions.DescribeTable` and `GetColumnValues` call
  `Adapter.parse_qualified_name/2` + `Adapter.validate_identifier/3`.
  Action names and tool schemas unchanged; only the dispatch path
  differs.

#### Module reorganization

- **`Lotus.SQL.*` → `Lotus.Source.Adapters.Ecto.SQL.*`.** Internal
  SQL-specific modules relocated out of the universal code path:
  `FilterInjector`, `SortInjector`, `Transformer`, `Sanitizer`,
  `Validator`, `Identifier`. Universal code reaches the same
  functionality through `Lotus.Source.Adapter` callbacks
  (`validate_statement/3`, `validate_identifier/3`,
  `parse_qualified_name/2`, `apply_filters/3`, `apply_sorts/3`).
  `Lotus.SQL.Transformer.transform/2` was split into
  `strip_quoted_variables/1`, `transform_wildcards/2`, and
  `transform_pg_intervals/1`; custom dialects implement
  `transform_statement/1` composed from those helpers. The old
  `Lotus.SQL.*` paths no longer exist.

- **`Lotus.SQL.OptionalClause` → `Lotus.Query.OptionalClause`**
  (elevated, not hidden). The `[[ ... ]]` / `{{var}}` template syntax
  is language-agnostic — SQL, JSON DSLs, Cypher, any textual format
  — so it lives in the universal namespace now. Adapters with AST
  representations apply this before serialization.

- **`FilterInjector.apply/5`** (shared helper called by dialects)
  accepts `params` (existing parameter list) and `placeholder_fn`
  (database-specific placeholder generator), returns a `{sql, params}`
  tuple.

#### Supervisor

- **`Lotus.Supervisor.start_link/1`** registers under the fixed name
  `Lotus.Supervisor` by default and collapses
  `{:error, {:already_started, pid}}` into `{:ok, pid}`. Host
  applications that started multiple unnamed Lotus supervisors in the
  same BEAM will now see the first call succeed and subsequent calls
  return the existing supervisor's pid. Pass `supervisor_name:` to run
  multiple named instances.

#### Requirements

- **Minimum Elixir version raised from 1.17 to 1.18, and minimum
  Erlang/OTP raised from 26 to 27.** CI now covers Elixir 1.18 / 1.19 /
  1.20 across OTP 27–29. Elixir 1.17 and OTP 26 are no longer supported;
  apps on those versions must upgrade their toolchain before moving to
  v1.0.

### Added

- **Cache entry options are read from config.** `:max_bytes`, `:compress`
  and `:lock_timeout` were declared in `Lotus.Config.cache_config/0` but
  nothing read them from the application environment: the first two worked
  only as a per-call `:cache` option and `:lock_timeout` was unreachable
  from every caller, so it was always 10 seconds. They are deployment
  policy, so they now come from `config :lotus, cache: %{...}`, and a
  per-call `:cache` option still overrides them. New:
  `Lotus.Config.cache_entry_options/0` and `Lotus.Cache.build_options/2`,
  which replaces the two private copies that had drifted apart.
- **Renamed config keys now fail loudly.** `:ecto_repo`, `:data_repos` and
  `:default_repo` were dropped silently by the config loader, so an app
  upgrading from 0.16 was told `:storage_repo` was missing rather than that
  the key had moved. Lotus now raises and names every renamed key it finds.
- **A stale `data_repo` attribute is rejected.** `Lotus.create_query/1` and
  `update_query/2` used to drop the unpermitted key and save the query with
  no source, which then resolved to the default source at run time — a
  multi-source host silently queried the wrong database. The changeset now
  returns an error on `:data_source` instead.
- **Bound query variables in middleware payloads.** `:before_query` and
  `:after_query` plugs receive a `:vars` key with the merged variable map
  (defaults plus caller-supplied values, keyed by variable name), or `%{}`
  for a raw `Lotus.run_statement/3`. Plugs can enforce rules on the values a
  user picked — maximum date ranges, tenant checks — without parsing the
  statement. See the middleware guide for a date-range limit example (#97).
- **`Lotus.Config.t()` lists every configuration key**, including
  `:allow_unrestricted_resources`, `:ai`, `:source_adapters`,
  `:trusted_source_adapters`, `:source_resolver`, `:visibility_resolver`
  and `:middleware`.
- **An empty middleware config clears the compiled pipeline** —
  `Lotus.Middleware.compile/1` used to ignore an empty or missing config,
  so a config reload could add middleware but never take it away. It now
  erases the compiled pipeline, which also lets a host app (or a test)
  turn middleware off at runtime.

- **`:dynamic_options` feature atom** — `supports_feature?/2` now answers
  a documented `:dynamic_options` question: whether a query against this
  source can return a flat list of values suitable for populating a
  variable's dropdown. Every built-in SQL dialect (Postgres, MySQL,
  SQLite, and the generic Ecto fallback) answers `true`; adapters whose
  query language returns shaped documents rather than rows answer
  `false`, and the dashboard then offers manual option entry only
  (elixir-lotus/lotus_web#127).

- **`editor_config/1` exposes two optional extension points** —
  `:dialect_spec` (SQL tokenizer options: identifier quotes, operator
  chars, hash / slash / dollar-quoted string rules, PL/SQL quoting,
  etc., forwarded verbatim to CodeMirror's `SQLDialect.define()`) and
  `:context_schema` (structural JSON DSL completion schema: per-parent
  valid keys, marker atoms for field-name / nested-query / named-
  aggregation lookups, and value-literal lists). External SQL adapters
  declaring `:dialect_spec` reach tokenization parity with the
  built-in PG/MySQL Lezer grammars; JSON DSL adapters (Elasticsearch,
  future OpenSearch) declare a `:context_schema` that drives parent-
  aware autocomplete in `lotus_web`. Mirroring the `ai_context`
  sanitization philosophy, `editor_config/1` payloads are capped at
  the `Lotus.Source.Adapter` dispatch layer: `:keywords` and `:types`
  at 2000 entries each, `:functions` at 500, `:context_schema.root`
  at 200, `:context_schema.children` at 500, unknown top-level keys
  dropped, with a one-time `Logger.warning/1` per `(adapter, field)`
  truncation (deduped via `:persistent_term`) so a noisy or compromised
  adapter can't ship a huge payload over LiveView to every editor
  session (elixir-lotus/lotus_web#126).

- **First-party non-SQL reference adapter `Lotus.Test.InMemoryAdapter`**
  (in `test/support/`). Implements the full `Lotus.Source.Adapter`
  contract against an in-memory dataset using a structured DSL map as
  the `%Statement{}` payload (`%{from, where, order_by, limit, offset}`)
  — no SQL text, no Jason encoding, no driver dependency. Exercises
  `substitute_variable/5` + `substitute_list_variable/5` via
  `{:var, name}` markers embedded in the `:where` clause, and declares
  per-feature AI capabilities. Serves as both a test fixture and a
  starting template for external non-Ecto adapters, with coverage in
  `test/lotus/source/adapters/in_memory_adapter_test.exs`,
  `test/integration/non_sql/in_memory_end_to_end_test.exs`, and
  `test/lotus/ai/in_memory_adapter_ai_test.exs` (35 tests total).

- **`Lotus.AI.supports?(source_name, feature)`** and
  **`Lotus.AI.unsupported_reason(source_name, feature)`** — UIs gate
  AI buttons per-source per-feature, reading
  `ai_context.capabilities`. Reasons from untrusted adapters are
  replaced with a generic fallback at the dispatch layer.

- **`Lotus.UnsupportedOperatorError`** exception raised when a filter
  operator is not in the adapter's declared support list.

- **`:scope` option on all discovery functions**
  (`list_schemas/2`, `list_tables/2`, `describe_table/3`,
  `list_relations/2`, `get_table_stats/3`). Opaque term passed to the
  visibility resolver and hashed into the cache key — enables
  context-aware visibility rules (per-role, per-tenant) with correct
  per-scope caching. When `nil` (the default), cache keys and behavior
  are identical to pre-scope versions. Discovery middleware payloads
  include `:scope`.

- **Per-scope cache invalidation** via `Lotus.invalidate_scope/1`
  (delegates to `Lotus.Cache.invalidate_scope/1`). Selectively clears
  all cached entries associated with a specific scope without flushing
  the entire cache, using tag-based invalidation (#195).

- **`:after_discover` middleware event** fires after any discovery
  call alongside the kind-specific `:after_list_*` event. Payload is
  uniform `%{kind:, source:, result:, scope:, context:}`. Lets a
  single middleware module handle every discovery kind by dispatching
  on `:kind` (#173).

- **Middleware exception safety** — raised exceptions inside
  middleware `call/2` are caught and surfaced as
  `{:error, exception}` instead of propagating uncaught. The rescue
  is scoped to the individual `call/2` invocation so subsequent
  middleware never runs (#177).

- **`:preload` option on `Lotus.Dashboards.list_dashboards/1` and
  `list_dashboards_by/1`** for eager-loading associations (e.g.
  `:cards`) in a single query. Fixes N+1 patterns in callers that need
  card counts or card lists alongside the dashboard list
  (elixir-lotus/lotus_web#103).

- **Documentation** — new guide `guides/upgrading-to-v1.md` with a
  10-step upgrade checklist covering every breaking change in this
  release. Rewritten `guides/source-adapters.md` to the v1.0 contract.
  New `guides/custom-resolvers.md` for `Lotus.Source.Resolver` and
  `Lotus.Visibility.Resolver` extension points (#176).

- **`Lotus.TaskSupervisor`** added to the supervision tree. Dashboard
  card execution uses `Task.Supervisor.async` instead of bare
  `Task.async`, giving proper OTP supervision and fault tolerance
  (#169).

- **Typespecs on `Lotus.Cache` public API** for Dialyzer coverage
  against the cache facade (#161).

### Changed

- **Schema-introspection telemetry emits `:source`, not `:repo`.** The
  `[:lotus, :schema, :introspection, :*]` events carried the source name
  under `:repo` while the query events used `:source` for the same value.
  Handlers matching on `:repo` must be updated.
- **The guides were rewritten against the v1 code.** Every guide was audited
  callback by callback and key by key: the configuration, caching and
  introspection guides still taught pre-v1 config keys and removed
  functions, the adapter guide's callback table did not match the
  behaviour, and several examples could not have run. `guides/schema-introspection.md`
  now ships with the docs; it was never listed in the extras before.

- `:sha256` column masks hash a rendered form of values that are neither text
  nor binary, so digests change for those columns: a `NaiveDateTime` now
  hashes `"2024-01-01T00:00:00"` rather than `"2024-01-01 00:00:00"`, and an
  array hashes its JSON form rather than a charlist. Text and binary columns
  hash exactly the bytes they did before, and `Decimal` renders identically
  either way. Re-key anything that stores or joins on these digests.
- `Lotus.Config.load!/0` caches the validated config in
  `:persistent_term` instead of re-running
  `NimbleOptions.validate/2` on every accessor call.
  `Lotus.Config.reload!/0` refreshes the cached value (called from
  `Lotus.Supervisor.init/1` at boot, and available to tests that
  mutate `Application` env). `load!/1` with explicit opts still
  validates without touching the cache (#178).
- `Lotus.can_run?/2` now reuses the private `prepare_variables/2`
  helper instead of duplicating default-merge logic inline (#156).
- Shared filter → sort → pagination → cache → execute pipeline
  extracted from `Lotus.run_statement/3` and `Lotus.run_query/2` into
  a single private `execute_with_options/7` helper (#160).
- Discovery middleware (`:after_list_*`) now runs outside the schema
  cache callback, so context-sensitive filtering is no longer cached
  by the first caller's context and served to later callers.
  Side-effecting middleware that undercounted by running only on
  cache misses will now run on every call (#173).
- Discovery middleware that raises now propagates the exception
  instead of being silently converted to `{:error, message}`
  (matching `:before_query` / `:after_query` behaviour in
  `Lotus.Runner`) — middleware should return `{:halt, reason}` for
  error conditions, not raise (#173).
- `guides/middleware.md` documented the `:after_describe_table`
  payload key as `:table_schema`, but `Lotus.Schema` actually sends
  `:columns` (plus the previously-undocumented `:table_name` and
  `:schema` keys). Documentation now matches the code (#173).

### Fixed

- **Normalizing a `Decimal` no longer depends on which Decimal an
  application resolved.** `Lotus.Normalizer` rendered one with
  `Decimal.to_string/3` and `max_digits: :infinity`, so a numeric wider than
  Decimal's default output cap renders in full instead of raising. That arity
  arrived in Decimal 2.4.0, and Lotus pins no Decimal of its own, so an
  application on an older one got an `UndefinedFunctionError` the moment a
  query returned a numeric column. The impl now picks its arity at compile
  time, the way `Lotus.JSON` picks its JSON library. Both branches render the
  same output, since the versions without the option have no cap to lift.

- `Lotus.Result.Statistics` normalizes string values through
  `Lotus.Value.to_display_string/1` before measuring them. Columns whose
  values are not valid UTF-8 (PostgreSQL `bytea`, for example) raised
  `ArgumentError` from `String.length/1`; they now report the Base64 form
  the UI and exports already show, `:min_length` and `:max_length` are
  always grapheme counts of that displayed form, and `:top_values` is
  always safe to JSON-encode. Raw 16-byte UUID binaries report as UUID
  strings rather than an `inspect/1` representation.
- Column masking renders values that are neither text nor binary instead of
  failing the query. A `:sha256` or `{:partial, opts}` mask on a `jsonb`
  column raised `protocol String.Chars not implemented for type Map`, which
  surfaced as a query error rather than a masked row. Such values now go
  through `Lotus.Value.to_display_string/1`, the same rendering the UI and
  exports use.
- `describe_table/3` and `get_table_stats/3` now propagate adapter
  errors (permission denied, connection errors) instead of masking
  them as "Table not found" (#189).
- `Lotus.Storage.Query.compile/2` uses falsy supplied values
  (`false`, `0`) correctly instead of short-circuiting through `||`
  and falling back to the variable's default. `nil` supplied values
  still fall back to the default (#163).
- `Lotus.Normalizer` for `URI` now renders URIs as URL strings via
  `URI.to_string/1` instead of `inspect/1`, which produced struct
  representations (`%URI{...}`) (#159).
- `Lotus.Config.cache_namespace/0` returns a consistent default
  regardless of cache configuration state. The previous implementation
  returned `"lotus:v0"` when no cache was configured and `"lotus:v1"`
  when a cache was configured without an explicit namespace (#165).
- `Lotus.Normalizer` for `Decimal` renders values of any width instead
  of raising `ArgumentError`. Decimal 3.0 caps `Decimal.to_string/2`
  output at 6178 digit characters, but query results can exceed that
  (an unconstrained PostgreSQL `numeric` allows 131072 integer digits).
  The error escaped `Lotus.Result.to_encodable/1` and every
  `Lotus.Export.Value` path; the implementation now passes
  `max_digits: :infinity`.

### Security

- The `{:partial, opts}` column mask no longer returns a value in full when
  `:keep_first` plus `:keep_last` covers its whole length. A four-character
  value under `keep_last: 4` came through unmasked; such a value is now
  masked completely.
- The `{:partial, opts}` column mask hides every byte of a value that is not
  valid UTF-8 instead of measuring it as text. `String.length/1` and
  `String.slice/1` report unreliable lengths for such binaries, which let a
  `bytea` value pass through the mask intact.
- Filter values are parameterized (bound as `$1`, `?`) instead of
  string-interpolated, eliminating SQL-injection risk via crafted
  filter values (#152).
- Column names in `FilterInjector` and `SortInjector` are validated
  against `[a-zA-Z_][a-zA-Z0-9_]*` via
  `Lotus.Source.Adapters.Ecto.SQL.Identifier`, rejecting names with
  spaces, quotes, semicolons, or other special characters (#152).
- Nested block-comment depth is tracked in `Runner`'s
  `skip_block_comment/1` so the single-statement parser matches
  PostgreSQL's nested block-comment semantics. The previous
  implementation exited at the first `*/`, which could let a second
  statement slip past `assert_single_statement/1` when hidden inside
  a nested comment (#164).
- `Lotus.Config.cache_namespace/0` now returns a consistent `"lotus:v1"` default regardless of whether a cache is configured, eliminating an inconsistency where the un-configured path returned `"lotus:v0"` (#165)
- `Lotus.Normalizer` implementation for `URI` now uses `URI.to_string/1` instead of `inspect/1`, producing the actual URL string rather than the `%URI{}` struct representation (#159)
- Propagate `Repo.transaction/1` errors from `Dashboards.reorder_dashboard_cards/2` instead of unconditionally returning `:ok`. Spec updated to `:ok | {:error, term()}` (#157)
- Use `Task.Supervisor` instead of bare `Task.async` for dashboard card execution, ensuring proper OTP supervision and fault tolerance. Added `Lotus.TaskSupervisor` to the supervision tree.
- Cache validated `Lotus.Config` in `:persistent_term` to avoid repeated `NimbleOptions.validate/2` on every accessor call. Config is eagerly validated once at boot from `Lotus.Supervisor.init/1`; a new `Lotus.Config.reload!/0` refreshes the cached value when the application environment changes (e.g. in tests) (#154)
- Clarify in the installation and caching guides that Lotus's supervisor starts automatically with the `:lotus` OTP application — consumers do not need to add `Lotus` to their own supervision tree to enable caching
- Add `@spec` annotations to all public functions in `Lotus.Cache` (`get/1`, `put/4`, `get_or_store/4`, `delete/1`, `invalidate_tags/1`, `enabled?/0`) to improve discoverability and Dialyzer coverage (#161)
- `guides/middleware.md` documented the `:after_get_table_schema` payload key as `:table_schema`, but `Lotus.Schema` actually sends `:columns` (plus the previously-undocumented `:table_name` and `:schema` keys). Middleware written to the documented contract would have raised `KeyError`. Doc now matches the code (#173)
- Discovery middleware (`:after_list_*`) previously ran **inside** the schema cache callback, so context-sensitive filtering was cached by the first caller's context and served to later callers with different contexts. The middleware pipeline now runs outside the cache; only the raw, visibility-filtered adapter result is cached. Side-effecting middleware (e.g. audit logging) that previously undercounted by logging only on cache misses will now run on every call — adjust if this change in volume matters for your use case (#173)
- Discovery middleware that raises an exception now propagates the exception to the caller instead of being converted to `{:error, message}`. The previous conversion was an incidental side-effect of an adapter-level `try/rescue` that wrapped the middleware pipeline; after the cache refactor above, middleware runs outside that rescue. This matches the existing behavior of `:before_query` / `:after_query` middleware in `Lotus.Runner`. Middleware should return `{:halt, reason}` for error conditions, not raise (#173)

### Dependencies

Security advisories resolved by these bumps:

- Bumped `decimal` from 2.4.1 to 3.1.1 — CVE-2026-32686 (unbounded
  exponent enables unauthenticated DoS). Major release: `parse/1` and
  `cast/1` now reject inputs wider than 34 digits, returning `:error`
  (`Lotus.Storage.TypeCaster` surfaces this as a cast error), and the
  default context precision moves from 28 to 34.
- Bumped `mint` from 1.7.1 to 1.10.0 — CVE-2026-48861, CVE-2026-48862,
  CVE-2026-49753, CVE-2026-49754, CVE-2026-56810, CVE-2026-58229,
  CVE-2026-59246, CVE-2026-59249, CVE-2026-82728 (response smuggling,
  HTTP/2 CONTINUATION floods, unbounded buffering).
- Bumped `postgrex` from 0.22.0 to 0.22.4 — CVE-2026-32687,
  CVE-2026-58225, CVE-2026-66838 (SQL injection via notification
  channel name, the `:comment` option, and dollar-quote replay).
- Bumped `req` from 0.5.17 to 0.7.4 — CVE-2026-49755, CVE-2026-49756
  (decompression-bomb DoS, multipart header injection).
- Bumped `hpax` from 1.0.3 to 1.0.4 — CVE-2026-58226 (unbounded HPACK
  integer decoding).

Supporting bumps required to reach the versions above:

- Bumped `ecto` from 3.13.5 to 3.14.2
- Bumped `ecto_sql` from 3.13.5 to 3.14.0
- Bumped `ecto_sqlite3` from 0.22.0 to 0.24.1
- Bumped `myxql` from 0.8.2 to 0.9.0
- Bumped `req_llm` from 1.11.0 to 1.22.0
- Bumped `telemetry` from 1.4.1 to 1.4.2
- Transitively bumped `db_connection` to 2.10.2, `elixir_make` to
  0.10.0, `exqlite` to 0.40.0, `finch` to 0.23.0, `jsv` to 0.22.0,
  `llm_db` to 2026.9.1, `server_sent_events` to 1.1.0, `splode` to
  0.3.2, `texture` to 1.2.1, and `zoi` to 0.18.7

No `mix.exs` requirements changed; every update fits the existing
version constraints.

## [0.16.4] - 2026-03-10

### Fixed

- **FIX:** Remove `@derive {Lotus.JSON.encoder(), ...}` from `Result` struct that caused `{:invalid_byte, 255}` crashes when query results contained raw UUID binaries from PostgreSQL. Added `Result.to_encodable/1` for explicit JSON-safe serialization with value normalization. Regression introduced in v0.16.0 (#135)

### Changed

- **REFACTOR:** Extract `Lotus.Normalizer` protocol from `Lotus.Export.Normalizer` into a top-level module for general-purpose value normalization (UUID binaries, Dates, Decimals, Postgrex/MyXQL types). `Lotus.Export.Value` now delegates to `Lotus.Normalizer`. **`Lotus.Export.Normalizer` has been removed** — if you implemented this protocol for custom types, implement `Lotus.Normalizer` instead.
- **NEW:** Added `guides/middleware.md` documentation for the middleware pipeline

## [0.16.3] - 2026-03-08

### Fixed

- **FIX:** Accept date-only strings (e.g. `"2025-07-01"`) when casting to `:datetime` type — the `TypeCaster` now falls back to parsing as a `Date` and converts to midnight (`~N[2025-07-01 00:00:00]`) instead of raising "Invalid datetime format". This fixes a regression where query variables typed as `:date` were overridden by auto-detected `:datetime` column types from the database

## [0.16.2] - 2026-03-08

### Fixed

- **FIX:** Strip trailing semicolons from SQL queries before wrapping them in CTEs in `FilterInjector` and `SortInjector` — queries ending with `;` (e.g. CTE queries) would trigger the "Only a single statement is allowed" error when filters or sorts were applied
- **NEW:** Extract shared `Lotus.SQL.Sanitizer` module for SQL string cleanup helpers used by injectors

## [0.16.1] - 2026-03-08

### Fixed

- **FIX:** Wrap raw LLM provider errors in `Lotus.AI.Error` domain exceptions before returning them to callers — raw errors from ReqLLM (containing API endpoints, stack traces, provider metadata) are now logged server-side and replaced with user-safe error structs: `RateLimitError`, `AuthenticationError`, `ServerError`, `TimeoutError`, `ServiceError`

## [0.16.0] - 2026-03-08

### Added

- **NEW:** Middleware pipeline for query execution and schema discovery hooks (`Lotus.Middleware`)
  - [Plug](https://hexdocs.pm/plug/readme.html)-style `init/1` + `call/2` callbacks with `{:cont, payload}` / `{:halt, reason}` control flow
  - Query events: `:before_query`, `:after_query`
  - Discovery events: `:after_list_schemas`, `:after_list_tables`, `:after_get_table_schema`, `:after_list_relations`
  - Compiled to `:persistent_term` at startup for zero-overhead runtime dispatch
  - Opaque `:context` option allows user data to be provided to middleware (e.g. current user) through all middleware
- **NEW:** Result filtering via `:filters` option on `Lotus.run_query/2` and `Lotus.run_sql/3`
  - Pass a list of `Lotus.Query.Filter` structs to apply WHERE conditions on top of any query
  - Filters are applied by wrapping the original query in a CTE, so they work safely with any SQL complexity (joins, subqueries, unions, etc.)
  - Supports operators: `=`, `!=`, `>`, `<`, `>=`, `<=`, `LIKE`, `IS NULL`, `IS NOT NULL`
  - Source-aware: each database adapter (PostgreSQL, MySQL, SQLite) handles its own identifier quoting via new `quote_identifier/1` and `apply_filters/2` callbacks on `Lotus.Source`
  - New `Lotus.Query.Filter` struct for source-agnostic filter representation
  - New `Lotus.SQL.FilterInjector` shared helper for SQL-based sources
- **NEW:** Result sorting via `:sorts` option on `Lotus.run_query/2` and `Lotus.run_sql/3`
  - Pass a list of `Lotus.Query.Sort` structs to apply ORDER BY on top of any query
  - Sorts are applied by wrapping the original query in a CTE, so they work safely with any SQL complexity (joins, subqueries, unions, existing ORDER BY, etc.)
  - Supports `:asc` and `:desc` directions
  - Source-aware: each database adapter handles its own identifier quoting via new `apply_sorts/2` callback on `Lotus.Source`
  - New `Lotus.Query.Sort` struct for source-agnostic sort representation
  - New `Lotus.SQL.SortInjector` shared helper for SQL-based sources
- **FIX:** AI SQL generation now validates plain SQL responses (without `` ```sql `` code blocks) against the database using EXPLAIN before rejecting them — valid SQL is accepted, conversational text is still rejected as `{:error, {:unable_to_generate, content}}` ([#127](https://github.com/elixir-lotus/lotus/issues/127))
- **NEW:** `Lotus.SQL.Validator` — validates SQL syntax against the database without executing, using EXPLAIN. Neutralizes `{{var}}` and `[[...]]` template syntax before validation
- **NEW:** `Lotus.AI.Actions.ValidateSQL` — AI tool action that lets the LLM validate its SQL against the database before returning it
- **NEW:** `Lotus.Variables` — universal utilities for `{{variable}}` template syntax: `regex/0`, `extract_names/1`, `neutralize/2`. Consolidates the variable regex previously duplicated across `OptionalClause`, `Query`, and `QueryOptimizer`
- **NEW:** `Lotus.SQL.OptionalClause.strip_brackets/1` — strips `[[` / `]]` brackets unconditionally, keeping inner content. Used by `Validator` and `QueryOptimizer` for preparing SQL for EXPLAIN
- **FIX:** `Lotus.Source.param_placeholder/4` and `Lotus.Source.limit_offset_placeholders/3` no longer hardcode a fallback to PostgreSQL when the repo is `nil` — they now resolve via the configured default data repo
- **NEW:** Optional variables with [[ ]] syntax
- **NEW:** Column-level statistics for query results (`Lotus.Result.Statistics`)
  - Computes per-column statistics from in-memory result sets without additional database queries
  - Numeric columns: min, max, avg, median, sum, distinct count, null count/percentage, histogram (10 bins)
  - String columns: distinct count, top values with counts, null count/percentage, min/max length
  - Temporal columns: earliest, latest, null count/percentage, distribution over time
  - Supports `Date`, `DateTime`, `NaiveDateTime`, `Time`, `Decimal`, and standard Elixir types
  - Public API: `compute/2` (single column), `compute_all/1` (all columns), `detect_column_type/2`
- **NEW:** Telemetry integration for observability
  - Query execution events: `[:lotus, :query, :start]`, `[:lotus, :query, :stop]`, `[:lotus, :query, :exception]`
  - Cache operation events: `[:lotus, :cache, :hit]`, `[:lotus, :cache, :miss]`, `[:lotus, :cache, :put]`
  - Schema introspection events: `[:lotus, :schema, :introspection, :start]`, `[:lotus, :schema, :introspection, :stop]`
  - New `Lotus.Telemetry` module with event reference documentation
  - Telemetry guide with setup instructions and LiveDashboard integration example
- **NEW:** AI-powered query optimization suggestions (`Lotus.AI.suggest_optimizations/1`)
  - Analyzes SQL queries and execution plans to suggest performance improvements
  - Returns categorized suggestions with type (index/rewrite/schema/configuration) and impact level (high/medium/low)
  - Uses EXPLAIN plan analysis combined with AI to provide actionable recommendations
  - Schema-aware: uses `get_table_schema` tool to inspect relevant tables
  - Handles Lotus-specific `{{variable}}` and `[[optional clause]]` syntax — sanitizes before EXPLAIN, preserves original SQL for AI analysis
- **NEW:** AI-powered query explanation (`Lotus.AI.explain_query/1`)
  - Get plain-language explanations of what a SQL query does
  - Supports explaining a full query or a selected fragment (e.g., a single JOIN, a HAVING clause)
  - Fragment mode sends the full query as context so even isolated terms are explained accurately
  - Understands Lotus-specific `{{variable}}` and `[[optional clause]]` syntax and explains their runtime behavior
  - Schema-aware: uses `get_table_schema` tool to inspect relevant tables for richer explanations
- **NEW:** `Lotus.AI.Action` behaviour and `Lotus.AI.Tool.from_action/2` for declarative AI tool definitions
  - Define tools as modules with `name/0`, `description/0`, `schema/0` (NimbleOptions), and `run/2` callbacks
  - `Tool.from_action/2` converts action modules to `ReqLLM.tool()` structs with automatic JSON Schema generation
  - Supports parameter binding via `:bind` option to hide/pre-fill parameters from the LLM
  - Built-in actions: `ListSchemas`, `ListTables`, `GetTableSchema`, `GetColumnValues`, `ListDataSources`, `ExecuteSQL`
- **NEW:** `Lotus.AI.Tool.run/4` — shared tool-calling loop that replaces duplicated loops in `SQLGenerator`, `QueryOptimizer`, and `QueryExplainer`
- **NEW:** `Lotus.SQL.Identifier` — shared module for SQL identifier validation and parsing
  - Validates identifiers against `[a-zA-Z_][a-zA-Z0-9_]*` to prevent SQL injection in interpolated values
  - `validate_identifier!/2` and `validate_search_path!/1` guard Postgres `search_path` and SQLite `PRAGMA` interpolations
  - Consolidates `parse_table_name/1`, `validate_identifier/2`, and `validate_table_parts/2` previously in `Lotus.AI.Actions.Helpers`
- Added `JSON.Encoder` derive for `Lotus.Result` struct

### Breaking

- Replaced `langchain` dependency with `req_llm` for AI query generation
  - Removed provider abstraction layer (`Lotus.AI.Provider` behaviour, `Lotus.AI.ProviderRegistry`, and individual provider modules)
  - New `Lotus.AI.SQLGenerator` module replaces `Lotus.AI.Providers.Core`
  - AI config simplified from separate `provider` + `model` keys to a single `model` key using ReqLLM's `"provider:model"` format (e.g., `"openai:gpt-4o"`, `"anthropic:claude-sonnet-4-5-20250514"`)
  - All providers supported by ReqLLM are now available (OpenAI, Anthropic, Google, Groq, Mistral, and more)
  - `generate_query/1` and `generate_query_with_context/1` return `model` (full model string) instead of `provider`

### Changed

- Refactored `SQLGenerator`, `QueryExplainer`, and `QueryOptimizer` to use `Action` modules + `Tool.from_action/2` instead of inline tool construction
- Replaced duplicated tool-calling loops in each AI module with shared `Tool.run/4`
- Replaced per-module usage normalization with shared `Tool.normalize_usage/1`
- Removed `Lotus.AI.Tools.SchemaTools` — replaced by `Lotus.AI.Actions.*` modules

## [0.15.0] - 2026-03-05

### Added

- **NEW:** `read_only: false` option for `run_sql` — disables the application-level deny list, allowing write queries (INSERT, UPDATE, DELETE, DDL). Single-statement validation and visibility rules still apply.
- **NEW:** AI-generated query variable configurations alongside SQL
  - LLM can now produce `{{variable}}` placeholders with full variable metadata (type, widget, label, default, list, static_options, options_query)
  - System prompt teaches the LLM when and how to generate variables (only on explicit user request, never proactively)
  - Smart options strategy: `static_options` via `get_column_values()` for small cardinality, `options_query` for dynamic/large sets
  - `extract_variables/1` parser for ```` ```variables ```` JSON blocks with normalization (type validation, widget/list defaults, nil stripping)
  - `extract_response/1` unified extractor combining SQL and variable extraction for providers
  - All providers (OpenAI, Anthropic, Gemini) return `variables` in their response map
  - `generate_query/1` and `generate_query_with_context/1` now include `variables` in the result
  - Conversation history preserves and formats variable context across multi-turn exchanges

### Changed

- `Lotus.AI.Provider.response` type now includes a `variables` field
- `Conversation.add_assistant_response/4` accepts an optional `variables` parameter (defaults to `[]`)
- Providers use `SQLGeneration.extract_response/1` instead of `extract_sql/1` for response parsing
- Fixed cache adapter constraint that prevented custom cache adapters from being used

### Dependencies

- Bumped `langchain` from 0.5.2 to 0.6.0
- Bumped `ecto_sql` from 3.13.4 to 3.13.5
- Bumped `credo` from 1.7.16 to 1.7.17

## [0.14.0] - 2026-02-16

### Added

- **NEW:** List variable support for multi-value query parameters (e.g., `IN (...)` clauses)
  - Variables with `list: true` expand to multiple SQL placeholders at execution time
  - Correct parameter index sequencing when mixing list and scalar variables
  - Per-element type casting for list values (e.g., `:number` casts each element individually)
  - Automatic normalization of comma-separated strings into lists (e.g., `"US, UK, DE"` → `["US", "UK", "DE"]`)
  - Support for all database adapters (PostgreSQL `$1, $2, $3`, MySQL/SQLite `?, ?, ?`)
  - Validation that list variables contain at least one value
  - Added `list` boolean field to `QueryVariable` schema (defaults to `false`)

## [0.13.0] - 2026-02-10

### Added

- **NEW:** Long-running conversation support for AI-powered query generation
  - Multi-turn conversations with context retention across messages
  - Conversational refinement of generated queries based on user feedback
  - Enhanced error detection and query optimization capabilities
  - Support for iterative query improvements without starting from scratch
  - Replaces previous "fire and forget" single-request model with stateful conversations

### Changed

- **BREAKING:** Minimum Elixir version bumped from 1.16 to 1.17 (required by `langchain` dependency)

## [0.12.0] - 2026-02-10

### Added

- **NEW (EXPERIMENTAL):** AI-powered SQL query generation from natural language
  - Support for OpenAI (GPT-4, GPT-4o), Anthropic (Claude), and Google Gemini models
  - Schema-aware query generation with tool-based introspection
  - Automatic discovery of schemas, tables, columns, and enum values
  - Multi-turn conversations with LLM for complex queries
  - Respects Lotus visibility rules - AI sees only what users see
  - Configuration-based setup (no database changes required)
  - `Lotus.AI.generate_query/1` API for programmatic access
  - Four introspection tools: `list_schemas()`, `list_tables()`, `get_table_schema()`, `get_column_values()`
  - Provider-agnostic architecture with shared tool implementations
  - Disabled by default - requires explicit configuration
  - See "AI Query Generation" section in README for setup instructions

### Changed

- Added `langchain` as a required dependency (needed for AI features)
- AI features are opt-in via configuration - no impact if not configured

## [0.11.0] - 2026-02-04

### Added

- **NEW:** Dashboard support for combining multiple queries into interactive, shareable views
  - Create dashboards with cards arranged in a 12-column grid layout
  - Card types: query results, text, headings, and links
  - Dashboard-level filters that map to query variables across cards
  - Public sharing via secure tokens
  - Parallel query execution with configurable timeouts
  - ZIP export with CSV per card
- **NEW:** Automatic type casting system for query variables with intelligent column type detection
- **NEW:** `Lotus.Storage.TypeHandler` behaviour for implementing custom database type handlers
- **NEW:** Custom type handler registry system via `Application.get_env(:lotus, :type_handlers)`
- **NEW:** Support for complex PostgreSQL types:
  - Array types (`integer[]`, `text[]`, etc.) with element-wise casting
  - Enum types (`USER-DEFINED` types) with pass-through handling
  - Composite types with JSON input support
  - PostgreSQL array format parsing (supports both `{1,2,3}` and `[1,2,3]` formats)
- **NEW:** `Lotus.Storage.SchemaCache` for caching column type information
- **NEW:** `Lotus.Storage.TypeMapper` for mapping database types to Lotus internal types
- **NEW:** `Lotus.Storage.TypeCaster` for converting string values to database-native formats
- **NEW:** `Lotus.Storage.VariableResolver` for automatic variable-to-column binding detection
- Added support for `:time` type with ISO8601 time parsing (e.g., "10:30:00")
- Added graceful fallback handling when schema cache is unavailable (defaults to `:text` type)
- Added "cast only when needed" optimization - text and enum types pass through without casting
- Added comprehensive logging for type detection failures (debug/warning levels)
- Added support for schema-qualified table names in automatic type detection (e.g., `public.users`)
- Added custom type handler validation to ensure handlers implement required callbacks

### Changed

- Enhanced query variable system to automatically detect column types from database schema
- Enhanced type casting to prioritize automatic detection for non-text types, falling back to manual types
- Improved error messages for type casting failures with helpful format hints

## [0.10.0] - 2026-01-05

### Added

- **NEW:** `Lotus.Cache.Cachex` adapter for local or distributed in-memory caching using [Cachex](https://hexdocs.pm/cachex/)
- **NEW:** Query visualization storage with opaque config (validation delegated to consumers)
- **NEW:** `Lotus.Viz` module for visualization CRUD operations
- **NEW:** Visualization config validation against query results
- Added `list_visualizations/1`, `create_visualization/2`, `update_visualization/2`, `delete_visualization/1` delegations to main `Lotus` module
- Added `validate_visualization_config/2` for validating visualization configs against result columns
- **NEW:** Column-level visibility rules with masking support (`:allow`, `:omit`, `:mask`, `:error`)
- **NEW:** `Lotus.Visibility.Policy` module for policy creation and validation
- **NEW:** `Lotus.Preflight.Relations` module for cleaner preflight relation management

### Changed

- **INTERNAL:** Comprehensive Credo-based code quality improvements:
  - Eliminated deeply nested functions by extracting helper functions
  - Reduced cyclomatic complexity across multiple modules
  - Replaced `unless/else` patterns with cleaner `if/else` structures
  - Converted single-clause `with` statements to more appropriate `case` statements
  - Refactored complex `cond` statements to use pattern matching
  - Improved function naming conventions (e.g., `is_repo_module?` → `repo_module?`)
  - Configured selective exclusions for `MapJoin` warnings where readability is prioritized
  - Enhanced code maintainability and testability without changing public APIs

## [0.9.2] - 2025-09-07

- Added `Lotus.Export.stream_csv/2` to export the full result page by page

## [0.9.1] - 2025-09-05

### Added

- Added windowed pagination capped at max 1000 pages to prevent performance degradation

## [0.9.0] - 2025-09-04

### Added
- Added `num_rows`, `duration_ms`, and `command` attributes to `Lotus.Result` struct returned by query execution
- Added comprehensive error messages for type conversion failures in query variables
- Added support for both integer and float parsing in `:number` type variables

### Changed
- **BREAKING:** Enhanced `QueryVariable.static_options` to support multiple input formats but normalize output to `%{value: String.t(), label: String.t()}` maps

### Fixed
- Fixed type casting errors that previously showed generic "Missing required variable" instead of specific type conversion issues
- Fixed number type variables to properly handle both integers (`"123"`) and floats (`"123.45"`)
- Fixed date type variables to show clear error messages for invalid date formats
- Improved error messages to distinguish between truly missing variables and type conversion failures

#### Data Migration Required

If you have existing queries stored in your database with `static_options` in the old format, you will need to migrate them. See the [Migration Guide in README.md](README.md#upgrading-from-versions--090) for detailed instructions and migration script.

## [0.8.0] - 2025-09-03

### Added
- **NEW:** Two-level schema and table visibility system with schema rules taking precedence over table rules
- **NEW:** Comprehensive export system with CSV, JSON, and JSONL support for Lotus.Result structs
- Added `schema_visibility` configuration for controlling which schemas are accessible through Lotus
- Added schema visibility functions to `Lotus.Visibility` module:
  - `allowed_schema?/2` - Check if a schema is visible
  - `filter_schemas/2` - Filter a list of schemas by visibility rules
  - `validate_schemas/2` - Validate that all requested schemas are visible
- Added `builtin_schema_denies/1` callback to Source behaviour for adapter-specific system schema filtering
- Added automatic schema visibility filtering to `list_schemas` and `list_tables` functions
- Added implementation of `list_schemas` for all database adapters:
  - PostgreSQL: Returns actual schema names from `information_schema.schemata`
  - MySQL: Returns database names as schemas
  - SQLite: Returns empty list (no schema support)
- Added comprehensive MySQL adapter tests in `Lotus.SchemaTest` covering all schema introspection functions
- Added `Lotus.Export` module with `to_csv/1`, `to_json/1`, and `to_jsonl/1` functions for exporting query results
- Added protocol-based `Lotus.Export.Normalizer` system for database value normalization with support for:
  - All basic Elixir types (atoms, numbers, strings, booleans, dates/times)
  - Database-specific types (PostgreSQL ranges, intervals, INET, geometric types)
  - Binary data handling (UUIDs, Base64 encoding for non-UTF-8 data)
  - Collections (maps preserved for JSON, stringified for CSV)
  - Decimal types with proper NaN/Infinity handling
- Added battle-tested UUID binary handling using `Ecto.UUID.load/1`
- Added comprehensive test coverage for all export functionality and edge cases
- Added NimbleCSV integration for robust CSV generation with proper escaping
- Added central `Lotus.Value` module providing unified interface for value normalization across JSON/CSV/UI contexts

### Changed
- **BREAKING:** Renamed `Lotus.QueryResult` to `Lotus.Result` for cleaner API naming with the introduction of `Lotus.Value`

### Fixed
- Fixed SQL quoting in `get_table_stats` to use adapter-specific quote characters (backticks for MySQL, double quotes for PostgreSQL)
- Fixed MySQL builtin_denies to properly filter system tables with database-specific schema names
- Fixed PostgreSQL and MySQL schema tests to correctly expect errors (not empty results) for non-existent tables

## [0.7.0] - 2025-09-01

### Added
- **NEW:** Comprehensive caching system with adapter behaviour and ETS backend
- **NEW:** OTP application and supervisor support for production deployment
- Added `Lotus.Application` and `Lotus.Supervisor` for managed cache backend lifecycle
- Added `Lotus.child_spec/1` and `Lotus.start_link/1` for supervision tree integration
- Added `Lotus.Cache` behaviour for implementing custom cache adapters
- Added `Lotus.Cache.ETS` adapter providing in-memory caching with TTL support
- Added cache configuration with predefined profiles (`:results`, `:options`, `:schema`) that ship with built-in defaults and support custom TTL strategies
- Added cache namespace support for multi-tenant applications
- Added tag-based cache invalidation for targeted cache clearing
- Added cache modes: default caching, `:bypass` (skip cache), `:refresh` (update cache)
- Added cache key generation based on SQL, parameters, repository, search path, and Lotus version
- Added cache integration for both `run_sql/3` and `run_query/2` functions
- Added cache integration for all Schema functions (`list_tables/2`, `get_table_schema/3`, `get_table_stats/3`, `list_relations/2`)
- Added cache options passing (`max_bytes`, `compress`) through the API layer
- Added built-in cache profile defaults: `:results` (60s TTL), `:schema` (1h TTL), `:options` (5m TTL) - available without any configuration

### Enhanced
- Enhanced `run_sql/3` and `run_query/2` to automatically use configured cache when available
- Enhanced all Schema functions with read-through caching using appropriate profiles (`:schema` for metadata, `:results` for statistics)
- Enhanced cache system with automatic adapter detection and graceful fallback when no adapter configured
- Enhanced cache configuration with profile-specific TTL settings and runtime overrides
- **MAJOR:** Refactored schema introspection system to be completely database-agnostic with proper caching of table schema resolution queries

### Changed
- **BREAKING:** Renamed `Lotus.Adapter` behaviour to `Lotus.Source` in preparation for caching functionality and to support future non-SQL data sources
- **BREAKING:** Renamed adapter modules from `Lotus.Adapters.*` to `Lotus.Sources.*` (`Lotus.Sources.Postgres`, `Lotus.Sources.MySQL`, `Lotus.Sources.SQLite3`, `Lotus.Sources.Default`)
- **BREAKING:** Renamed `Lotus.SourceUtils` module to `Lotus.Sources` and expanded its functionality to include data source registration, dynamic module resolution, and comprehensive source management utilities
- **INTERNAL:** Moved all database-specific schema operations (`list_tables`, `get_table_schema`, `resolve_table_schema`) from `Lotus.Schema` to respective source modules for better separation of concerns
- **INTERNAL:** `Lotus.Schema` is now completely database-agnostic and delegates all DB-specific operations to source modules
- **PERFORMANCE:** Added caching to `resolve_table_schema` queries to eliminate the expensive "which schema is this table in?" database lookups that were being repeatedly executed

### Fixed
- Fixed schema introspection for SQLite databases by properly handling schema-less database architecture (empty schemas list instead of `["public"]`)

## [0.6.0] - 2025-08-31

### Added
- Added `Lotus.can_run?/1` and `Lotus.can_run?/2` functions to check if a query has all required variables available before execution
- Added `Lotus.SQL.Transformer` for transforming SQL queries to ensure database-specific syntax compatibility when using lotus variables
- Added `Lotus.SourceUtils` module providing utility functions for detecting data source types and feature support across adapters
- Added comprehensive interval query transformation support for PostgreSQL (INTERVAL syntax, make_interval functions)
- Added quoted wildcard pattern transformation for database-specific string concatenation (supports both PostgreSQL || and MySQL CONCAT)
- Added quoted variable placeholder stripping for cleaner parameter binding
- Added `reset_read_only/1` callback to adapter behaviour for resetting database sessions back to read-write mode after query execution

### Enhanced
- Enhanced query execution to automatically transform SQL statements based on target database adapter before parameter binding

### Fixed
- **CRITICAL:** Fixed database session persistence issue where session-level settings (`PRAGMA query_only` for SQLite, `SET SESSION TRANSACTION READ ONLY` and `max_execution_time` for MySQL) were not being properly restored after query execution, causing connection pool pollution that could break subsequent operations. Lotus now uses a robust snapshot/restore pattern to preserve and restore original session state for each database connection.

## [0.5.4] - 2025-08-29

### Fixed
- Fixed incomplete `@type opts()` specification - added missing `:repo` and `:vars` options to eliminate Dialyzer type errors

## [0.5.3] - 2025-08-29

### Enhanced
- Added type-specific SQL parameter placeholders for MySQL adapter supporting date, datetime, time, number, integer, boolean, and json types
- Added type-specific SQL parameter placeholders for PostgreSQL adapter supporting date, datetime, time, number, integer, boolean, and json types
- Added `extract_variables_from_statement/1` function to extract unique variable names from SQL statements in order of first occurrence
- Added `get_option_source/1` function to QueryVariable module to determine if options come from query or static sources

### Fixed
- Added proper type casting in parameter placeholders to ensure correct SQL data type handling across database adapters

## [0.5.2] - 2025-08-28

### Enhanced
- Enhanced `Lotus.run_query/2` variable resolution to properly merge default variable values with runtime overrides via `vars` option
- Improved `Lotus.run_query/2` documentation with comprehensive examples showing variable resolution order, type casting, and usage patterns

### Fixed
- Removed non-functional identifier variable substitution (e.g., `{{table}}` for table names) that would cause Ecto adapter crashes
- Clarified documentation that variables are only safe for SQL values (WHERE clauses, ORDER BY values), never for identifiers like table or column names

## [0.5.1] - 2025-08-27

### Fixed
- Fixed error handling for optional Ecto adapters - removed hardcoded references to specific adapter error structs (`Postgrex.Error`, `MyXQL.Error`, `Exqlite.Error`) to prevent compilation crashes when those adapters are not installed in host applications
- Added MySQL preflight authorization support with intelligent alias resolution and schema-qualified table parsing

### Changed
- Refactored adapter error formatting to use dynamic error type checking instead of pattern matching on specific error structs

## [0.5.0] - 2025-08-26

### Added
- Introduced `Lotus.Adapter` behaviour with dedicated implementations for PostgreSQL, SQLite, MySQL, and Default
- Added MySQL support with full adapter implementation using `:myxql` dependency
- Added `default_repo` configuration option for cleaner multi-database setup
- Added `param_placeholder/3` callback to adapter behaviour for generating database-specific SQL parameter placeholders
- Added `builtin_denies/1` callback to allow adapters to define system table filtering rules
- Added `handled_errors/0` callback to allow adapters to declare which exceptions they format
- Added MySQL development environment setup with Docker Compose

### Changed
- **BREAKING:** Removed `param_style/1` API in favor of `param_placeholder/4` facade that delegates to adapters
- **BREAKING:** Storage repo no longer used as fallback for query execution - only data repos are valid execution targets
- Enhanced configuration validation to require `default_repo` when multiple data repositories are configured
- Refactored error formatting to delegate based on `handled_errors/0`, ensuring cleaner and more extensible error handling
- Refactored table visibility system to use adapter-specific `builtin_denies/1` for system table filtering
- Consolidated adapter tests into a single facade-level `Lotus.AdapterTest` covering all supported databases

## [0.4.0] - 2025-08-26

### Added
- Database-level read-only protection for SQLite using `PRAGMA query_only` (SQLite 3.8.0+)
- Comprehensive CTE (Common Table Expression) destructive operation tests for both PostgreSQL and SQLite

### Changed
- **BREAKING:** Replaced `var_defaults` field with structured `variables` field for enhanced UI integration
- **BREAKING:** Changed variable placeholder syntax from `{var}` to `{{var}}` for better parsing
- **BREAKING:** Database schema migration removes `var_defaults` column and adds `variables` column to `lotus_queries` table
- Enhanced QueryVariable schema with type definitions (text, number, date), widget controls (input, select), labels, and option support
- Added `static_options` field for predefined dropdown choices
- Added `options_query` field for dynamic dropdown population from database queries
- Added validation to ensure select widgets define either `static_options` or `options_query`

## [0.3.3] - 2025-08-25

### Changed
- Improved table visibility rules: bare string patterns (e.g., `"api_keys"`) now match table names across all schemas in PostgreSQL, not just nil/empty schemas. This provides a more intuitive API where `"api_keys"` blocks the table in any schema, while `{"public", "api_keys"}` blocks it only in the public schema.

## [0.3.2] - 2025-08-25

- Change `statement` col from varchar to text

## [0.3.1] - 2025-08-25

- Specify `repo` option in `Lotus.run_sql`

## [0.3.0] - 2025-08-25

- **BREAKING:** Removed `tags` field from queries - queries no longer support tagging/filtering by tags
- **BREAKING:** Changed query field from `query` (map with `sql` and `params`) to `statement` (string)
- Add smart variable support with `{var}` placeholders in SQL statements
- Add `var_defaults` field to queries for providing default variable values
- Add comprehensive adapter tests for `Lotus.Adapter` module
- Add `get_query` to fetch queries without raising when they don't exist

## [0.2.0] - 2025-01-21

- **BREAKING:** Removed support for fk and pk configuration options
- **BREAKING:** Changed configuration structure - `repo` config replaced with `ecto_repo` and `data_repos`
- **BREAKING:** Removed unused `prefix` option from query execution opts (was never implemented)
- **BREAKING:** `list_tables` now returns `{schema, table}` tuples instead of just table names
- Add PostgreSQL per-query `search_path` support for multi-schema applications
- Add `search_path` field to stored queries for automatic schema resolution
- Add runtime `search_path` override option for ad-hoc queries
- Add `search_path` validation to prevent injection attacks
- Add preflight authorization support for `search_path` (EXPLAIN uses same path as execution)
- Add multi-schema support to `list_tables`, `get_table_schema`, and `get_table_stats`
- Add `list_relations` function to return tables with schema information
- Add schema-aware table discovery with `:schema`, `:schemas`, and `:search_path` options
- Add multi-database support with PostgreSQL and SQLite
- Add table visibility controls for enhanced security
- Add support for multiple data repositories with flexible routing
- Add `data_repo` field to stored queries for automatic repository selection
- Add comprehensive development environment setup with sample data
- Add read-only repository configuration guidance

## [0.1.0] - 2025-01-09
- Initial release
- Query storage, execution, and basic filtering
- Read-only SQL runner with safety checks
