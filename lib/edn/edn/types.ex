defmodule Edn.Types do
  @moduledoc """
  Token and type definitions for the EDN parser.
  """

  @type token ::
          {:string, String.t()}
          | {:integer, integer()}
          | {:float, float()}
          | {:keyword, atom()}
          | {:symbol, String.t()}
          | {:char, String.t()}
          | :true
          | :false
          | :nil
          | :open_map
          | :close_map
          | :open_vector
          | :close_vector
          | :open_list
          | :close_list
          | :open_set
          | {:tag, String.t()}
          | :discard
end
