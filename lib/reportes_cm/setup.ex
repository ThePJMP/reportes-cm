defmodule ReportesCm.Setup do
  use Ash.Domain, otp_app: :reportes_cm

  resources do
    resource ReportesCm.Setup.Organization do
      define :create_organization, action: :create
    end

    resource ReportesCm.Setup.Category do
      define :upsert_category, action: :upsert
    end

    resource ReportesCm.Setup.ServiceTime do
      define :upsert_service_time, action: :upsert
    end

    resource ReportesCm.Setup.Campus do
      define :upsert_campus, action: :upsert
      define :map_campus, action: :map
    end

    resource ReportesCm.Setup.RoleMapping do
      define :create_role_mapping, action: :create
    end
  end
end
