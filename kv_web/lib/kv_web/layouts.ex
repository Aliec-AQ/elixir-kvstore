defmodule KvWeb.Layouts do
  use Phoenix.Component

  def root(assigns) do
    ~H"""
    <!DOCTYPE html>
    <html lang="en">
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <meta name="csrf-token" content={Phoenix.Controller.get_csrf_token()} />
        <title>KVStore</title>
        <link rel="stylesheet" href="/app.css" />
        <script src="/assets/phoenix/phoenix.min.js"></script>
        <script src="/assets/lv/phoenix_live_view.min.js"></script>
        <script>
          window.addEventListener("DOMContentLoaded", () => {
            const csrf = document.querySelector("meta[name='csrf-token']").content;
            new LiveView.LiveSocket("/live", Phoenix.Socket, { params: { _csrf_token: csrf } }).connect();
          });
        </script>
      </head>
      <body><%= @inner_content %></body>
    </html>
    """
  end
end
