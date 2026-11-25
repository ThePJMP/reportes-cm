defmodule ReportesCm.Setup.Campus.UniqueAliases do
  @moduledoc """
  An alias can't name two campuses: the resolver would pick one arbitrarily.
  Compared like the resolver does (ignoring accents, spaces and case), against the
  names and aliases of the organization's other campuses.
  """
  use Ash.Resource.Validation

  alias ReportesCm.Reports.Resolver
  alias ReportesCm.Setup.Campus

  @impl true
  def validate(changeset, _opts, _context) do
    mine = changeset.data
    aliases = Ash.Changeset.get_attribute(changeset, :aliases) || []

    taken =
      Campus
      |> Ash.read!(authorize?: false)
      |> Enum.filter(&(&1.id != mine.id and &1.organization_id == mine.organization_id))
      |> Enum.map(fn c -> {c, MapSet.new([c.name | c.aliases], &Resolver.normalize/1)} end)

    case Enum.find_value(aliases, &clash(&1, taken)) do
      nil ->
        :ok

      {name, campus} ->
        {:error, field: :aliases, message: "«#{name}» already names the campus #{campus.name}"}
    end
  end

  defp clash(name, taken) do
    wanted = Resolver.normalize(name)
    Enum.find_value(taken, fn {c, names} -> if wanted in names, do: {name, c} end)
  end
end
