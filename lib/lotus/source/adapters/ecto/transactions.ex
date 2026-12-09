defmodule Lotus.Source.Adapters.Ecto.Transactions do
  @moduledoc false

  # Tells a transaction Lotus opened from one its caller opened. A run goes
  # through a dialect's `execute_in_transaction/3` twice, the runner's
  # transaction around the statement's, so `repo.in_transaction?/0` alone is
  # true inside every run; what matters to a dialect is whether the caller
  # was already in a transaction when Lotus was called.

  @doc "Runs `fun`, the transaction of a run, as one Lotus opened on `repo`."
  @spec own(module(), (-> result)) :: result when result: term()
  def own(repo, fun) do
    key = {__MODULE__, repo}

    case Process.get(key) do
      true ->
        fun.()

      nil ->
        Process.put(key, true)

        try do
          fun.()
        after
          Process.delete(key)
        end
    end
  end

  @doc "Whether `repo` is in a transaction its caller opened, not Lotus."
  @spec callers?(module()) :: boolean()
  def callers?(repo), do: repo.in_transaction?() and Process.get({__MODULE__, repo}) != true
end
