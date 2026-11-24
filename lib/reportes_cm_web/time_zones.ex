defmodule ReportesCmWeb.TimeZones do
  @moduledoc """
  IANA time zones for the selector. Short list (Spanish-speaking churches);
  `Tz` doesn't expose its catalog. To add another zone, add it here.
  """

  use Gettext, backend: ReportesCmWeb.Gettext

  @groups [
    {gettext_noop("Mexico"),
     [
       {gettext_noop("Mexico City, Guadalajara, Monterrey"), "America/Mexico_City"},
       {"Cancún, Quintana Roo", "America/Cancun"},
       {"Mérida, Yucatán", "America/Merida"},
       {"Chihuahua", "America/Chihuahua"},
       {"Hermosillo, Sonora", "America/Hermosillo"},
       {"Mazatlán, Sinaloa", "America/Mazatlan"},
       {"Tijuana, Baja California", "America/Tijuana"}
     ]},
    {gettext_noop("Central America and the Caribbean"),
     [
       {"Guatemala", "America/Guatemala"},
       {"El Salvador", "America/El_Salvador"},
       {"Honduras", "America/Tegucigalpa"},
       {"Nicaragua", "America/Managua"},
       {"Costa Rica", "America/Costa_Rica"},
       {gettext_noop("Panama"), "America/Panama"},
       {gettext_noop("Dominican Republic"), "America/Santo_Domingo"},
       {"Puerto Rico", "America/Puerto_Rico"},
       {"Cuba", "America/Havana"}
     ]},
    {gettext_noop("South America"),
     [
       {"Colombia", "America/Bogota"},
       {gettext_noop("Peru"), "America/Lima"},
       {"Ecuador", "America/Guayaquil"},
       {"Venezuela", "America/Caracas"},
       {"Bolivia", "America/La_Paz"},
       {"Chile", "America/Santiago"},
       {"Argentina", "America/Argentina/Buenos_Aires"},
       {"Uruguay", "America/Montevideo"},
       {"Paraguay", "America/Asuncion"},
       {gettext_noop("Brazil (São Paulo)"), "America/Sao_Paulo"}
     ]},
    {gettext_noop("United States and Canada"),
     [
       {gettext_noop("Eastern (New York)"), "America/New_York"},
       {gettext_noop("Central (Chicago)"), "America/Chicago"},
       {gettext_noop("Mountain (Denver)"), "America/Denver"},
       {gettext_noop("Pacific (Los Angeles)"), "America/Los_Angeles"},
       {"Toronto", "America/Toronto"}
     ]},
    {gettext_noop("Europe and others"),
     [{gettext_noop("Spain (Madrid)"), "Europe/Madrid"}, {"UTC", "Etc/UTC"}]}
  ]

  @doc "Grouped options; keeps `current` even if it isn't in the list."
  def options(current) do
    known = for {_, zones} <- @groups, {_, id} <- zones, do: id

    groups =
      if current in [nil, ""] or current in known,
        do: @groups,
        else: [{gettext_noop("Current"), [{current, current}]} | @groups]

    for {group, zones} <- groups do
      {translate(group), for({name, id} <- zones, do: {translate(name), id})}
    end
  end

  defp translate(text), do: Gettext.gettext(ReportesCmWeb.Gettext, text)

  def all, do: for({_, zones} <- @groups, {_, id} <- zones, do: id)
end
