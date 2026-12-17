require "json"

module HetznerApi
  module Cloud
    module Endpoints
      # Points d'accès `/zones/actions` : suivi des tâches asynchrones
      # rendues par les écritures DNS.
      class Actions
        def initialize(@client : Cloud::Client)
        end

        # Lit l'état d'une action.
        #
        # `GET /zones/actions/{id}`.
        def get(id : Int32 | Int64) : Action
          Action.from_any(@client.fetch("GET", "/zones/actions/#{id}", "action"))
        end

        # Attend la fin d'une action et la rend.
        #
        # Interroge l'API toutes les `interval` : chaque lecture compte
        # dans la limite de débit. Lève `ActionFailed` si l'action échoue,
        # `ActionTimeout` si elle est encore en cours après `timeout`.
        def wait(action : Action, interval : Time::Span = 1.second, timeout : Time::Span = 1.minute) : Action
          deadline = Time.instant + timeout
          while action.running?
            if Time.instant + interval > deadline
              raise ActionTimeout.new("Hetzner Cloud : action #{action.id} (#{action.command}) toujours en cours", action)
            end
            sleep interval
            action = get(action.id)
          end
          return action if action.success?
          raise ActionFailed.new(
            "Hetzner Cloud : échec de l'action #{action.id} (#{action.command}) : " \
            "#{action.error_code} : #{action.error_message}",
            action,
          )
        end
      end

      # Une tâche asynchrone de l'API. Le JSON complet est gardé dans `raw`.
      struct Action
        getter id : Int64
        getter command : String
        # `running`, `success` ou `error`.
        getter status : String
        getter error_code : String?
        getter error_message : String?
        getter raw : JSON::Any

        def initialize(@id, @command, @status, @raw, @error_code = nil, @error_message = nil)
        end

        def running? : Bool
          status == "running"
        end

        def success? : Bool
          status == "success"
        end

        def self.from_any(payload : JSON::Any) : Action
          error = payload["error"]?.try(&.as_h?)
          new(
            id: payload["id"].as_i64,
            command: payload["command"].as_s,
            status: payload["status"].as_s,
            error_code: error.try(&.["code"]?).try(&.as_s?),
            error_message: error.try(&.["message"]?).try(&.as_s?),
            raw: payload,
          )
        end
      end
    end
  end
end
