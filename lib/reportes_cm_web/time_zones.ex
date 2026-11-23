defmodule ReportesCmWeb.TimeZones do
  @moduledoc """
  Zonas horarias IANA para el selector. Lista corta (iglesias hispanohablantes);
  `Tz` no expone su catálogo. Para otra zona, se añade aquí.
  """

  @groups [
    {"México",
     [
       {"Ciudad de México, Guadalajara, Monterrey", "America/Mexico_City"},
       {"Cancún, Quintana Roo", "America/Cancun"},
       {"Mérida, Yucatán", "America/Merida"},
       {"Chihuahua", "America/Chihuahua"},
       {"Hermosillo, Sonora", "America/Hermosillo"},
       {"Mazatlán, Sinaloa", "America/Mazatlan"},
       {"Tijuana, Baja California", "America/Tijuana"}
     ]},
    {"Centroamérica y Caribe",
     [
       {"Guatemala", "America/Guatemala"},
       {"El Salvador", "America/El_Salvador"},
       {"Honduras", "America/Tegucigalpa"},
       {"Nicaragua", "America/Managua"},
       {"Costa Rica", "America/Costa_Rica"},
       {"Panamá", "America/Panama"},
       {"República Dominicana", "America/Santo_Domingo"},
       {"Puerto Rico", "America/Puerto_Rico"},
       {"Cuba", "America/Havana"}
     ]},
    {"Sudamérica",
     [
       {"Colombia", "America/Bogota"},
       {"Perú", "America/Lima"},
       {"Ecuador", "America/Guayaquil"},
       {"Venezuela", "America/Caracas"},
       {"Bolivia", "America/La_Paz"},
       {"Chile", "America/Santiago"},
       {"Argentina", "America/Argentina/Buenos_Aires"},
       {"Uruguay", "America/Montevideo"},
       {"Paraguay", "America/Asuncion"},
       {"Brasil (São Paulo)", "America/Sao_Paulo"}
     ]},
    {"Estados Unidos y Canadá",
     [
       {"Este (Nueva York)", "America/New_York"},
       {"Centro (Chicago)", "America/Chicago"},
       {"Montaña (Denver)", "America/Denver"},
       {"Pacífico (Los Ángeles)", "America/Los_Angeles"},
       {"Toronto", "America/Toronto"}
     ]},
    {"Europa y otros", [{"España (Madrid)", "Europe/Madrid"}, {"UTC", "Etc/UTC"}]}
  ]

  @doc "Opciones agrupadas; conserva `current` aunque no esté en la lista."
  def options(current) do
    known = for {_, zones} <- @groups, {_, id} <- zones, do: id

    if current in [nil, ""] or current in known,
      do: @groups,
      else: [{"Actual", [{current, current}]} | @groups]
  end

  def all, do: for({_, zones} <- @groups, {_, id} <- zones, do: id)
end
