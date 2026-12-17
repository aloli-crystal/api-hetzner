require "json"

module HetznerApi
  module Cloud
    module Endpoints
      # Points d'accès `/zones` : lecture des zones DNS du projet.
      #
      # Une zone se désigne par son identifiant ou par son nom (en
      # minuscules, sans point final, en Punycode s'il y a lieu).
      class Zones
        def initialize(@client : Cloud::Client)
        end

        # Liste les zones, toutes pages comprises.
        #
        # `GET /zones`, avec le filtre exact `name` s'il est donné.
        def list(name : String? = nil) : Array(Zone)
          query = {} of String => String
          query["name"] = name if name
          @client.list("/zones", "zones", query).map { |item| Zone.from_any(item) }
        end

        # Lit une zone par son nom ou son identifiant.
        #
        # `GET /zones/{id_or_name}`. Lève `NotFound` si elle n'existe pas.
        def get(id_or_name : String | Int32 | Int64) : Zone
          Zone.from_any(@client.fetch("GET", "/zones/#{Client.segment(id_or_name)}", "zone"))
        end
      end

      # Une zone DNS. Le JSON complet est gardé dans `raw`.
      struct Zone
        getter id : Int64
        getter name : String
        # `primary` (gérée par l'API) ou `secondary` (rrsets inaccessibles).
        getter mode : String
        # `ok`, `updating` ou `error` : état de la publication sur les
        # serveurs de noms.
        getter status : String
        # TTL par défaut des rrsets de la zone.
        getter ttl : Int32
        getter raw : JSON::Any

        def initialize(@id, @name, @mode, @status, @ttl, @raw)
        end

        def self.from_any(payload : JSON::Any) : Zone
          new(
            id: payload["id"].as_i64,
            name: payload["name"].as_s,
            mode: payload["mode"].as_s,
            status: payload["status"].as_s,
            ttl: payload["ttl"].as_i,
            raw: payload,
          )
        end
      end
    end
  end
end
