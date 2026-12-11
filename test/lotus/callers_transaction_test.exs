defmodule Lotus.CallersTransactionTest do
  @moduledoc """
  A query run inside a transaction the caller opened, as a host does to read
  rows it wrote earlier in it. PostgreSQL runs it and leaves the caller's
  transaction as it was; MySQL refuses a read-only query there, since it can
  make only the next transaction read-only.
  """

  use Lotus.Case, async: false

  alias Lotus.Fixtures
  alias Lotus.Query.Statement
  alias Lotus.Source.Adapter
  alias Lotus.Test.{MysqlRepo, Repo}

  @settings "SELECT current_setting('search_path'), current_setting('statement_timeout')"

  test "PostgreSQL reads the caller's rows and leaves its transaction as it was" do
    Repo.transaction(fn ->
      Fixtures.insert_user(%{name: "Written in the transaction", email: "w@example.com"})
      %{rows: [before]} = Repo.query!(@settings)

      assert {:ok, %{rows: [[1]]}} =
               Lotus.run_statement(
                 "SELECT count(*) FROM test_users WHERE email = 'w@example.com'",
                 [],
                 repo: "postgres",
                 search_path: "reporting, public"
               )

      assert %{rows: [^before]} = Repo.query!(@settings)
      assert %{rows: [["off"]]} = Repo.query!("SELECT current_setting('transaction_read_only')")
    end)
  end

  # The Ecto sandbox runs each test in a transaction that
  # `Repo.in_transaction?/0` does not report, and turns each transaction a
  # run opens into a savepoint: committing one would keep its SET LOCAL.
  test "PostgreSQL leaves the sandbox's transaction as it was" do
    %{rows: [before]} = Repo.query!(@settings)

    assert {:ok, %{rows: [[0]]}} =
             Lotus.run_statement("SELECT count(*) FROM test_users", [],
               repo: "postgres",
               search_path: "reporting, public"
             )

    assert {:ok, _plan} =
             Adapter.query_plan(
               Lotus.Source.get_source!("postgres"),
               %Statement{body: "SELECT count(*) FROM test_users", params: []},
               search_path: "reporting, public"
             )

    assert %{rows: [^before]} = Repo.query!(@settings)
    assert %{rows: [["off"]]} = Repo.query!("SELECT current_setting('transaction_read_only')")
  end

  test "PostgreSQL keeps a write in the sandbox's transaction and puts the settings back" do
    %{rows: [before]} = Repo.query!(@settings)

    assert {:ok, _} =
             Lotus.run_statement(
               "INSERT INTO test_users (name, email, inserted_at, updated_at) " <>
                 "VALUES ('Written by Lotus', 'l@example.com', now(), now())",
               [],
               repo: "postgres",
               read_only: false,
               search_path: "reporting, public"
             )

    assert %{rows: [^before]} = Repo.query!(@settings)

    assert %{rows: [[1]]} =
             Repo.query!("SELECT count(*) FROM test_users WHERE email = 'l@example.com'")
  end

  test "PostgreSQL opens no savepoint for a run outside the caller's transaction" do
    test_pid = self()
    handler = "lotus-savepoints-#{inspect(test_pid)}"

    :telemetry.attach(
      handler,
      [:lotus, :test, :repo, :query],
      fn _event, _measurements, %{query: query}, _ -> send(test_pid, {:query, query}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    assert {:ok, _} = Lotus.run_statement("SELECT 1", [], repo: "postgres")

    queries = collect([])
    assert Enum.any?(queries, &(&1 == "SELECT 1"))
    refute Enum.any?(queries, &(&1 =~ "SAVEPOINT"))
  end

  defp collect(acc) do
    receive do
      {:query, query} -> collect([query | acc])
    after
      0 -> acc
    end
  end

  @tag :mysql
  test "MySQL refuses a read-only query inside the caller's transaction" do
    MysqlRepo.transaction(fn ->
      assert {:error, message} = Lotus.run_statement("SELECT 1", [], repo: "mysql")
      assert message =~ "cannot run inside an open transaction on MySQL"
    end)
  end

  @tag :mysql
  test "MySQL runs a read-only query outside a transaction" do
    assert {:ok, %{rows: [[1]]}} = Lotus.run_statement("SELECT 1", [], repo: "mysql")
  end
end
