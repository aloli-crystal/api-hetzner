require "../errors"

module HetznerApi
  # Client de l'API Hetzner Cloud, limité à la gestion du DNS (zones et
  # rrsets). Voir `HetznerApi::Cloud::Client`.
  #
  # Les erreurs reprennent la hiérarchie de `HetznerApi::Error` :
  #
  # * `AuthenticationError` : HTTP 401 (`unauthorized`).
  # * `NotFound` : HTTP 404 (`not_found`).
  # * `Conflict` : HTTP 409 (`uniqueness_error`, `conflict`).
  # * `Cloud::RateLimited` : HTTP 429 (`rate_limit_exceeded`).
  # * `MaintenanceMode` : HTTP 403 `maintenance` et HTTP 503.
  # * `ApiError` : toute autre erreur, et toute réponse illisible.
  # * `Cloud::ActionFailed`, `Cloud::ActionTimeout` : voir
  #   `Endpoints::Actions#wait`.
  module Cloud
    # Limite de débit atteinte. `max_request` et `interval` viennent de
    # la classe mère : la limite de l'API Cloud est horaire.
    class RateLimited < HetznerApi::RateLimited
      # Requêtes restantes (en-tête `RateLimit-Remaining`).
      getter remaining : Int32?
      # Moment où le quota sera entièrement reconstitué (en-tête
      # `RateLimit-Reset`). Il remonte peu à peu : il n'est en général
      # pas nécessaire d'attendre jusque-là.
      getter reset_at : Time?

      def initialize(message : String, limit : Int32? = nil, @remaining : Int32? = nil, @reset_at : Time? = nil)
        super(message, max_request: limit, interval: limit ? 3600 : nil)
      end
    end

    # L'action asynchrone s'est terminée en erreur : la modification
    # demandée n'est pas appliquée.
    class ActionFailed < HetznerApi::Error
      getter action : Endpoints::Action

      def initialize(message : String, @action : Endpoints::Action)
        super(message)
      end
    end

    # L'action était toujours en cours à la fin du délai. Elle peut
    # encore aboutir : `Endpoints::Actions#wait` peut être relancé.
    class ActionTimeout < HetznerApi::Error
      getter action : Endpoints::Action

      def initialize(message : String, @action : Endpoints::Action)
        super(message)
      end
    end
  end
end
