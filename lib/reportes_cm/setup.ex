defmodule ReportesCm.Setup do
  use Ash.Domain, otp_app: :reportes_cm

  @doc "UI language of the organization (\"en\" until one is configured)."
  def language do
    case Ash.read!(ReportesCm.Setup.Organization) do
      [%{language: lang} | _] -> lang
      [] -> "en"
    end
  end

  @doc "ISO 4217 currency of the organization's money categories (\"MXN\" until configured)."
  def currency do
    case Ash.read!(ReportesCm.Setup.Organization) do
      [%{currency: c} | _] -> c
      [] -> "MXN"
    end
  end

  resources do
    resource ReportesCm.Setup.Organization do
      define :create_organization, action: :create
      define :get_organization_by_session, action: :read, get_by: [:waha_session]
    end

    resource ReportesCm.Setup.Settings

    resource ReportesCm.Setup.Category do
      define :upsert_category, action: :upsert
      define :classify_category, action: :classify
      define :set_category_synonyms, action: :set_synonyms
      define :add_category_synonym, action: :add_synonym
    end

    resource ReportesCm.Setup.ServiceTime do
      define :upsert_service_time, action: :upsert
    end

    resource ReportesCm.Setup.Campus do
      define :upsert_campus, action: :upsert
      define :map_campus, action: :map
      define :edit_campus, action: :details
    end

    resource ReportesCm.Setup.SynonymSuggestion

    resource ReportesCm.Setup.LeaderIdentifier

    resource ReportesCm.Setup.LeaderCampus
    resource ReportesCm.Setup.LeaderEvent

    resource ReportesCm.Setup.Leader do
      define :request_leader, action: :request
      define :attach_leader_ids, action: :attach_ids
      define :request_leader_campuses, action: :request_campuses
      define :authorize_leader, action: :authorize
      define :revoke_leader, action: :revoke
      define :edit_leader, action: :edit
    end
  end
end
