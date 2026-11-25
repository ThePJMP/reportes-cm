defmodule ReportesCm.Demo.Zones do
  @moduledoc """
  Demo catalog: 20 New York neighborhoods, two Small Groups each (n and n + 20).
  Each group has a `profile` (its pastoral "personality") that `Demo.Curves` and
  `Demo.Stories` turn into numbers and notes. Deterministic: no randomness.
  """

  # {zone, borough, latitude, longitude, ZIP}; order fixes the group numbers (SG 003 = Astoria).
  @zones [
    {"Washington Heights", "Manhattan", 40.8417, -73.9394, "10033"},
    {"Lower East Side", "Manhattan", 40.7150, -73.9843, "10002"},
    {"Astoria", "Queens", 40.7644, -73.9235, "11102"},
    {"Williamsburg", "Brooklyn", 40.7081, -73.9571, "11211"},
    {"Chelsea", "Manhattan", 40.7465, -74.0014, "10011"},
    {"Bushwick", "Brooklyn", 40.6944, -73.9213, "11237"},
    {"Flushing", "Queens", 40.7675, -73.8331, "11354"},
    {"Fordham", "Bronx", 40.8610, -73.8901, "10458"},
    {"Park Slope", "Brooklyn", 40.6710, -73.9814, "11215"},
    {"Jackson Heights", "Queens", 40.7557, -73.8831, "11372"},
    {"Bay Ridge", "Brooklyn", 40.6264, -74.0299, "11209"},
    {"South Bronx", "Bronx", 40.8168, -73.9177, "10454"},
    {"Corona", "Queens", 40.7499, -73.8620, "11368"},
    {"Crown Heights", "Brooklyn", 40.6694, -73.9422, "11213"},
    {"Harlem", "Manhattan", 40.8116, -73.9465, "10027"},
    {"Long Island City", "Queens", 40.7447, -73.9485, "11101"},
    {"Sunset Park", "Brooklyn", 40.6454, -74.0124, "11232"},
    {"Forest Hills", "Queens", 40.7185, -73.8448, "11375"},
    {"St. George", "Staten Island", 40.6437, -74.0735, "10301"},
    {"Inwood", "Manhattan", 40.8677, -73.9212, "10034"}
  ]

  # Everything not listed is :steady.
  @profiles %{
    3 => :growing,
    23 => :growing,
    11 => :declining,
    31 => :declining,
    7 => :closed,
    27 => :closed,
    15 => :burnout,
    35 => :strong,
    29 => :strong,
    19 => :ghost,
    30 => :spike,
    24 => :newborn
  }

  @first_names ~w(James Maria David Sarah Michael Jessica Daniel Ashley Chris Priya Marcus Elena Tyler Grace Kevin Naomi Andre Hannah Luis Rachel)
  @last_names ~w(Johnson Rivera Kim Okafor Patel Thompson Nguyen Cohen Morales Brown Santos Walker Chen Davis Romero Hughes Singh Foster Diaz Murphy)

  @doc "The 40 demo groups, ordered by number."
  def groups do
    for n <- 1..40,
        {zone, borough, lat, lon, postal} = Enum.at(@zones, rem(n - 1, 20)),
        code = n |> Integer.to_string() |> String.pad_leading(3, "0") do
      jitter = fn axis -> :erlang.phash2({n, axis}, 1000) / 1000 * 0.008 - 0.004 end

      %{
        n: n,
        code: code,
        name: "SG #{code} #{zone}",
        zone: zone,
        borough: borough,
        aliases: ["SG #{code}", "SG #{n}"],
        profile: Map.get(@profiles, n, :steady),
        lat: Float.round(lat + jitter.(:lat), 5),
        lon: Float.round(lon + jitter.(:lon), 5),
        postal_code: postal,
        address: "#{zone}, New York, NY",
        host_name:
          "#{Enum.at(@first_names, rem(n * 7, 20))} #{Enum.at(@last_names, rem(n * 3, 20))}",
        host_phone: "917" <> Integer.to_string(1_000_000 + :erlang.phash2({n, :tel}, 9_000_000))
      }
    end
  end
end
