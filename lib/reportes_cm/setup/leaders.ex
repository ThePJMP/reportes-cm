defmodule ReportesCm.Setup.Leaders do
  @moduledoc """
  Búsqueda y fusión de líderes por sus ids de chat y teléfonos. Es el único
  lugar que modifica esas listas, para no duplicar personas.
  """
  require Ash.Query

  alias ReportesCm.Setup
  alias ReportesCm.Setup.Leader

  def find_by_chat(org_id, chat_id) do
    Leader
    |> Ash.Query.filter(organization_id == ^org_id and fragment("? = ANY(?)", ^chat_id, chat_ids))
    |> Ash.read_one!(authorize?: false)
  end

  def find_by_phone(_org_id, nil), do: nil

  def find_by_phone(org_id, phone) do
    Leader
    |> Ash.Query.filter(organization_id == ^org_id and fragment("? = ANY(?)", ^phone, phones))
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(authorize?: false)
  end

  @doc """
  Autoriza (o restaura) al líder. Si aún no tiene campus, se le asignan los que pidió al
  escribir por primera vez, y sus mensajes retenidos pasan al flujo normal.
  """
  def authorize(%Leader{} = leader) do
    leader = Setup.authorize_leader!(leader, authorize?: false)

    leader =
      if leader.campus_ids == [] and leader.requested_campus_ids != [],
        do:
          Setup.edit_leader!(leader, %{campus_ids: leader.requested_campus_ids},
            authorize?: false
          ),
        else: leader

    ReportesCm.Reports.release_held(leader)
    leader
  end

  @doc "Suma un id (y teléfono) a un líder existente, sin repetir."
  def attach(leader, chat_id, phone) do
    Setup.attach_leader_ids!(
      leader,
      %{
        chat_ids: Enum.uniq(leader.chat_ids ++ [chat_id]),
        phones: Enum.uniq(leader.phones ++ List.wrap(phone))
      },
      authorize?: false
    )
  end

  @doc "Pasa los ids y teléfonos de `source` a `target` y borra `source`."
  def merge(%Leader{id: id}, %Leader{id: id} = target), do: target

  def merge(source, target) do
    target =
      Setup.attach_leader_ids!(
        target,
        %{
          chat_ids: Enum.uniq(target.chat_ids ++ source.chat_ids),
          phones: Enum.uniq(target.phones ++ source.phones)
        },
        authorize?: false
      )

    Ash.destroy!(source, authorize?: false)
    target
  end
end
