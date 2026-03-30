defmodule MusicCleanup.Db do
  @moduledoc """
  Thin wrapper around Exqlite.Sqlite3 providing open/close/execute/query.
  """

  @doc "Open a SQLite database at the given path. Use `:memory:` for in-memory."
  @spec open(String.t()) :: {:ok, Exqlite.Sqlite3.db()} | {:error, term()}
  def open(path) do
    Exqlite.Sqlite3.open(path)
  end

  @doc "Close an open database connection."
  @spec close(Exqlite.Sqlite3.db()) :: :ok | {:error, term()}
  def close(db) do
    Exqlite.Sqlite3.close(db)
  end

  @doc "Execute a statement that returns no rows (INSERT, UPDATE, CREATE, etc.)."
  @spec execute(Exqlite.Sqlite3.db(), String.t(), list()) :: :ok | {:error, term()}
  def execute(db, sql, params \\ []) do
    with {:ok, stmt} <- Exqlite.Sqlite3.prepare(db, sql),
         :ok <- bind_params(stmt, params),
         :done <- Exqlite.Sqlite3.step(db, stmt) do
      Exqlite.Sqlite3.release(db, stmt)
      :ok
    else
      {:error, _} = err -> err
      {:row, _} -> :ok
    end
  end

  @doc "Execute a query and return all rows as a list of lists."
  @spec query(Exqlite.Sqlite3.db(), String.t(), list()) :: {:ok, [[term()]]} | {:error, term()}
  def query(db, sql, params \\ []) do
    with {:ok, stmt} <- Exqlite.Sqlite3.prepare(db, sql),
         :ok <- bind_params(stmt, params) do
      rows = collect_rows(db, stmt, [])
      Exqlite.Sqlite3.release(db, stmt)
      {:ok, rows}
    end
  end

  defp bind_params(_stmt, []), do: :ok

  defp bind_params(stmt, params) do
    Exqlite.Sqlite3.bind(stmt, params)
  end

  defp collect_rows(db, stmt, acc) do
    case Exqlite.Sqlite3.step(db, stmt) do
      {:row, row} -> collect_rows(db, stmt, [row | acc])
      :done -> Enum.reverse(acc)
    end
  end
end
