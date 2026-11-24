defmodule ReportesCmWeb.AuthOverrides do
  use AshAuthentication.Phoenix.Overrides

  alias AshAuthentication.Phoenix.Components

  @button "w-full flex justify-center py-2 px-4 rounded-lg text-sm font-semibold " <>
            "text-white bg-[#0F2E2A] hover:bg-[#1a4a43] transition mt-4 mb-4"

  override Components.SignIn do
    set :root_class,
        "flex min-h-screen w-full flex-col items-center justify-center gap-6 bg-[#0F2E2A]/5 px-4"

    set :strategy_class,
        "mx-auto w-full max-w-sm rounded-2xl bg-white p-8 shadow-lg ring-1 ring-black/5"
  end

  override Components.Banner do
    # Default logo.svg is the Phoenix flame, so show text only.
    set :image_url, nil
    set :dark_image_url, nil
    set :image_class, "hidden"
    set :dark_image_class, "hidden"
    set :text, "SG Attendance"
    set :text_class, "text-2xl font-bold text-[#0F2E2A]"
  end

  override Components.Password.Input do
    set :submit_class, @button
  end

  override Components.Password.SignInForm do
    set :button_text, "Iniciar sesión"
    set :disable_button_text, "Entrando..."
  end

  override Components.MagicLink.Input do
    set :submit_class, @button
  end
end
