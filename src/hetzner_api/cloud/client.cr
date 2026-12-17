require "http/client"
require "json"
require "uri"

require "./errors"
require "./txt"
require "./endpoints/actions"
require "./endpoints/rrsets"
require "./endpoints/zones"

module HetznerApi
  module Cloud
    # URL de base de l'API Hetzner Cloud.
    BASE_URL = "https://api.hetzner.cloud/v1"

    # Nombre d'éléments demandés par page : le maximum de l'API.
    PER_PAGE = 50

    # Réponse HTTP brute. Les en-têtes portent la limite de débit, que le
    # transport du client Robot (`HetznerApi::HttpTransport`) n'expose pas.
    record Response,
      status : Int32,
      body : String,
      headers : HTTP::Headers = HTTP::Headers.new

    # Transport HTTP abstrait. Permet d'injecter un double en test.
    abstract class HttpTransport
      abstract def request(
        method : String,
        url : String,
        headers : HTTP::Headers,
        body : String,
      ) : Response
    end

    # Implémentation par défaut basée sur `HTTP::Client` de la stdlib.
    #
    # Les délais évitent qu'un renouvellement sans surveillance reste
    # bloqué. Les erreurs réseau (`IO::Error`) sont transmises telles
    # quelles : après une écriture, on ignore alors si elle a eu lieu.
    class DefaultHttpTransport < HttpTransport
      CONNECT_TIMEOUT = 10.seconds
      READ_TIMEOUT    = 30.seconds

      def request(method, url, headers, body) : Response
        uri = URI.parse(url)
        http = HTTP::Client.new(uri)
        http.connect_timeout = CONNECT_TIMEOUT
        http.read_timeout = READ_TIMEOUT
        response = http.exec(method, uri.request_target, headers, body.empty? ? nil : body)
        Response.new(response.status_code, response.body, response.headers)
      ensure
        http.try(&.close)
      end
    end

    # Client de l'API Hetzner Cloud, pour le DNS uniquement.
    #
    # Distinct de `HetznerApi::Client` (API Robot) : autre hôte, autre
    # authentification. Le jeton se crée dans la Hetzner Console, dans
    # un projet (Security → API Tokens), et ne vaut que pour ce projet.
    #
    # Aucune requête n'est relancée automatiquement, y compris après une
    # erreur de limite de débit : la décision revient à l'appelant.
    #
    # ```
    # client = HetznerApi::Cloud::Client.new(token: ENV["HCLOUD_TOKEN"])
    #
    # value = HetznerApi::Cloud.txt_value("condensé")
    # action = client.rrsets.add_records("example.com", "_acme-challenge", "TXT", [value])
    # client.actions.wait(action)
    # ```
    class Client
      getter base_url : String

      # Injection du transport HTTP (par défaut `DefaultHttpTransport`).
      property transport : HttpTransport

      def initialize(
        @token : String,
        @base_url : String = BASE_URL,
        @transport : HttpTransport = DefaultHttpTransport.new,
      )
        raise ArgumentError.new("jeton Hetzner Cloud vide") if @token.blank?
      end

      # Effectue un appel et rend le corps JSON décodé. `path` est relatif
      # à `base_url`, segments déjà encodés ; `body` est du JSON.
      #
      # Lève l'erreur typée correspondante (voir `HetznerApi::Cloud`).
      def call(
        method : String,
        path : String,
        query : Hash(String, String)? = nil,
        body : String = "",
      ) : JSON::Any
        url = @base_url + path
        url += "?" + URI::Params.encode(query) if query && !query.empty?

        headers = HTTP::Headers{
          "Authorization" => "Bearer #{@token}",
          "Accept"        => "application/json",
        }
        headers["Content-Type"] = "application/json" unless body.empty?

        handle_response(@transport.request(method, url, headers, body), "#{method} #{path}")
      end

      # Comme `call`, mais rend le champ `key` de la réponse. Lève
      # `ApiError` s'il manque.
      def fetch(method : String, path : String, key : String, body : String = "") : JSON::Any
        field(call(method, path, body: body), key, "#{method} #{path}")
      end

      # Lit toutes les pages d'une liste et rend les éléments du champ
      # `key`. Lève `ApiError` si la pagination est absente ou incohérente,
      # plutôt que de rendre une liste tronquée.
      def list(path : String, key : String, query = {} of String => String) : Array(JSON::Any)
        items = [] of JSON::Any
        page = 1_i64
        loop do
          params = query.merge({"page" => page.to_s, "per_page" => PER_PAGE.to_s})
          result = call("GET", path, params)
          items.concat(field(result, key, "GET #{path}").as_a)

          pagination = result.dig?("meta", "pagination").try(&.as_h?)
          raise invalid_pagination(path) unless pagination
          next_page = pagination["next_page"]?.try(&.as_i64?)
          return items unless next_page
          raise invalid_pagination(path) unless next_page > page
          page = next_page
        end
      end

      def zones : Endpoints::Zones
        @zones ||= Endpoints::Zones.new(self)
      end

      def rrsets : Endpoints::Rrsets
        @rrsets ||= Endpoints::Rrsets.new(self)
      end

      def actions : Endpoints::Actions
        @actions ||= Endpoints::Actions.new(self)
      end

      @zones : Endpoints::Zones?
      @rrsets : Endpoints::Rrsets?
      @actions : Endpoints::Actions?

      # N'affiche jamais le jeton ; vaut aussi pour `pp` et `pretty_inspect`.
      def inspect(io : IO) : Nil
        io << "#<" << self.class << " base_url=" << @base_url.inspect << '>'
      end

      # Encode un segment de chemin. `@` (apex) et `*` (wildcard) sont
      # permis tels quels dans un segment (RFC 3986, §3.3).
      #
      # Refuse les segments vides, `.` et `..`, qui désigneraient un autre
      # point d'accès que celui demandé.
      def self.segment(value : String | Int32 | Int64) : String
        text = value.to_s
        raise ArgumentError.new("segment d'URL invalide : #{text.inspect}") if text.in?("", ".", "..")
        URI.encode_path_segment(text).gsub(/%40|%2A/, {"%40" => "@", "%2A" => "*"})
      end

      private def handle_response(response : Response, request : String) : JSON::Any
        parsed = parse(response.body)
        status = response.status
        if 200 <= status < 300
          return parsed if parsed
          raise ApiError.new("Hetzner Cloud #{request} → HTTP #{status} : réponse vide ou illisible", status)
        end

        error = parsed.try(&.as_h?).try(&.["error"]?).try(&.as_h?)
        code = error.try(&.["code"]?).try(&.as_s?)
        detail = error.try(&.["message"]?).try(&.as_s?) || "erreur sans détail exploitable"
        message = redact("Hetzner Cloud #{request} → HTTP #{status}#{" (#{code})" if code} : #{detail}")
        raise build_error(status, code, message, response.headers)
      end

      private def build_error(status : Int32, code : String?, message : String, headers : HTTP::Headers) : HetznerApi::Error
        return MaintenanceMode.new(message) if status == 503 || code == "maintenance"

        case status
        when 401 then AuthenticationError.new(message)
        when 404 then NotFound.new(message)
        when 409 then Conflict.new(message)
        when 429
          RateLimited.new(
            message,
            limit: headers["RateLimit-Limit"]?.try(&.to_i?),
            remaining: headers["RateLimit-Remaining"]?.try(&.to_i?),
            reset_at: headers["RateLimit-Reset"]?.try(&.to_i64?).try { |seconds| Time.unix(seconds) },
          )
        else
          ApiError.new(message, status, code)
        end
      end

      # Rend le champ `key` d'une réponse. Lève `ApiError` s'il manque.
      def field(result : JSON::Any, key : String, request : String) : JSON::Any
        result.as_h?.try(&.[key]?) ||
          raise ApiError.new("Hetzner Cloud #{request} : champ « #{key} » absent de la réponse", 200)
      end

      private def invalid_pagination(path : String) : ApiError
        ApiError.new("Hetzner Cloud GET #{path} : pagination absente ou incohérente", 200)
      end

      private def parse(body : String) : JSON::Any?
        JSON.parse(body)
      rescue JSON::ParseException
        nil
      end

      # Masque le jeton si l'API le recopiait dans un message.
      private def redact(message : String) : String
        message.gsub(@token, "[jeton masqué]")
      end
    end
  end
end
