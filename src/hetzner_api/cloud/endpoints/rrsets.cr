require "json"

module HetznerApi
  module Cloud
    module Endpoints
      # Points d'accès `/zones/{id_or_name}/rrsets` : jeux
      # d'enregistrements DNS, identifiés par leur nom et leur type.
      #
      # * Le nom est relatif à la zone, en minuscules, sans point final ;
      #   l'apex s'écrit `@`.
      # * Les valeurs sont au format de l'API. Pour un TXT, elles sont
      #   entre guillemets : voir `HetznerApi::Cloud.txt_value`.
      # * Les écritures sont asynchrones : elles rendent une `Action`, à
      #   passer à `Actions#wait` pour savoir si elle a abouti.
      # * Seules les zones en mode `primary` sont acceptées ; sinon
      #   `ApiError` avec le code `incorrect_zone_mode`.
      class Rrsets
        def initialize(@client : Cloud::Client)
        end

        # Liste les rrsets de la zone, toutes pages comprises, avec un
        # filtre exact sur le nom et le type.
        #
        # `GET /zones/{id_or_name}/rrsets`.
        def list(zone : String | Int32 | Int64, name : String? = nil, type : String? = nil) : Array(Rrset)
          query = {} of String => String
          query["name"] = name if name
          query["type"] = type if type
          @client.list(zone_path(zone), "rrsets", query).map { |item| Rrset.from_any(item) }
        end

        # Lit un rrset. Lève `NotFound` s'il n'existe pas.
        #
        # `GET /zones/{id_or_name}/rrsets/{rr_name}/{rr_type}`.
        def get(zone : String | Int32 | Int64, name : String, type : String) : Rrset
          Rrset.from_any(@client.fetch("GET", rrset_path(zone, name, type), "rrset"))
        end

        # Crée un rrset. Sans `ttl`, celui de la zone s'applique.
        #
        # `POST /zones/{id_or_name}/rrsets`.
        def create(
          zone : String | Int32 | Int64,
          name : String,
          type : String,
          records : Array(String) | Array(Record),
          ttl : Int32? = nil,
        ) : {Rrset, Action}
          path = zone_path(zone)
          result = @client.call("POST", path, body: build_body(records, ttl, name, type))
          rrset, action = {"rrset", "action"}.map { |key| @client.field(result, key, "POST #{path}") }
          {Rrset.from_any(rrset), Action.from_any(action)}
        end

        # Ajoute des enregistrements sans toucher à ceux du rrset. L'API
        # crée le rrset s'il n'existe pas.
        #
        # Si `ttl` est donné et que le rrset a déjà un TTL, les deux
        # doivent être égaux.
        #
        # `POST …/{rr_name}/{rr_type}/actions/add_records`.
        def add_records(
          zone : String | Int32 | Int64,
          name : String,
          type : String,
          records : Array(String) | Array(Record),
          ttl : Int32? = nil,
        ) : Action
          run_action("add_records", zone, name, type, build_body(records, ttl))
        end

        # Remplace tous les enregistrements d'un rrset *existant* ; son
        # TTL ne change pas (voir `change_ttl`). Pour un rrset absent,
        # utiliser `create`.
        #
        # `POST …/{rr_name}/{rr_type}/actions/set_records`.
        def set_records(
          zone : String | Int32 | Int64,
          name : String,
          type : String,
          records : Array(String) | Array(Record),
        ) : Action
          run_action("set_records", zone, name, type, build_body(records))
        end

        # Retire des enregistrements, désignés par leur valeur, sans
        # toucher aux autres. L'API supprime le rrset devenu vide.
        #
        # `POST …/{rr_name}/{rr_type}/actions/remove_records`.
        def remove_records(
          zone : String | Int32 | Int64,
          name : String,
          type : String,
          records : Array(String) | Array(Record),
        ) : Action
          run_action("remove_records", zone, name, type, build_body(records))
        end

        # Change le TTL d'un rrset existant, en secondes (60 au moins).
        # `nil` : le TTL par défaut de la zone s'applique.
        #
        # `POST …/{rr_name}/{rr_type}/actions/change_ttl`.
        def change_ttl(zone : String | Int32 | Int64, name : String, type : String, ttl : Int32?) : Action
          # `ttl` est obligatoire dans la requête, même nul.
          run_action("change_ttl", zone, name, type, {ttl: ttl}.to_json)
        end

        private def run_action(action : String, zone, name : String, type : String, body : String) : Action
          path = "#{rrset_path(zone, name, type)}/actions/#{action}"
          Action.from_any(@client.fetch("POST", path, "action", body))
        end

        private def zone_path(zone) : String
          "/zones/#{Client.segment(zone)}/rrsets"
        end

        private def rrset_path(zone, name : String, type : String) : String
          "#{zone_path(zone)}/#{Client.segment(name)}/#{Client.segment(type)}"
        end

        private def build_body(records, ttl : Int32? = nil, name : String? = nil, type : String? = nil) : String
          JSON.build do |json|
            json.object do
              json.field "name", name if name
              json.field "type", type if type
              json.field "ttl", ttl if ttl
              json.field "records" do
                json.array do
                  records.each do |record|
                    record = Record.new(record) if record.is_a?(String)
                    record.to_json(json)
                  end
                end
              end
            end
          end
        end
      end

      # Un enregistrement d'un rrset, identifié par sa valeur.
      struct Record
        include JSON::Serializable

        getter value : String
        getter comment : String?

        def initialize(@value : String, @comment : String? = nil)
        end
      end

      # Un jeu d'enregistrements. Le JSON complet est gardé dans `raw`.
      struct Rrset
        # `nom/TYPE`, par exemple `www/AAAA`.
        getter id : String
        getter name : String
        getter type : String
        # `nil` : le TTL par défaut de la zone s'applique.
        getter ttl : Int32?
        # L'API ne garantit pas leur ordre.
        getter records : Array(Record)
        # Identifiant de la zone.
        getter zone : Int64
        getter raw : JSON::Any

        def initialize(@id, @name, @type, @ttl, @records, @zone, @raw)
        end

        def values : Array(String)
          records.map(&.value)
        end

        def self.from_any(payload : JSON::Any) : Rrset
          new(
            id: payload["id"].as_s,
            name: payload["name"].as_s,
            type: payload["type"].as_s,
            ttl: payload["ttl"]?.try(&.as_i?),
            records: payload["records"].as_a.map { |item| Record.new(item["value"].as_s, item["comment"]?.try(&.as_s?)) },
            zone: payload["zone"].as_i64,
            raw: payload,
          )
        end
      end
    end
  end
end
