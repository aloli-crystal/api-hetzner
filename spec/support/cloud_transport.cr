require "../spec_helper"

# Jeton factice, sans rapport avec un vrai jeton Hetzner. Les specs
# vérifient qu'il ne ressort jamais dans un message ou un `inspect`.
CLOUD_TEST_TOKEN = "jeton-de-test-a-ne-jamais-afficher"

# Transport simulé de l'API Cloud : chaque requête consomme la réponse
# programmée suivante, dans l'ordre. Aucun accès réseau.
class FakeCloudTransport < HetznerApi::Cloud::HttpTransport
  record Request,
    method : String,
    url : String,
    headers : HTTP::Headers,
    body : String do
    def json : JSON::Any
      JSON.parse(body)
    end
  end

  getter requests = [] of Request
  @responses = Deque(HetznerApi::Cloud::Response).new

  def respond(status : Int32, body : String, headers : HTTP::Headers = HTTP::Headers.new) : self
    @responses << HetznerApi::Cloud::Response.new(status, body, headers)
    self
  end

  def request(method, url, headers, body) : HetznerApi::Cloud::Response
    @requests << Request.new(method, url, headers, body)
    @responses.shift? || raise "Aucune réponse programmée pour #{method} #{url}"
  end
end

# Serveur simulé qui garde l'état d'un seul rrset et applique les règles
# documentées de `add_records` (crée le rrset s'il manque, sinon ajoute)
# et de `remove_records` (supprime le rrset devenu vide).
class FakeRrsetServer < HetznerApi::Cloud::HttpTransport
  getter values = [] of String
  getter calls = [] of String

  def request(method, url, headers, body) : HetznerApi::Cloud::Response
    @calls << "#{method} #{url.split('/').last}"
    case url
    when .ends_with?("/actions/add_records")
      @values.concat(sent_values(body))
      respond(201, %({"action":#{cloud_action_json}}))
    when .ends_with?("/actions/remove_records")
      @values = @values - sent_values(body)
      respond(201, %({"action":#{cloud_action_json}}))
    when .ends_with?("/rrsets/_acme-challenge/TXT")
      return respond(404, cloud_error_json("not_found", "rrset not found")) if @values.empty?
      respond(200, %({"rrset":#{cloud_rrset_json("_acme-challenge", "TXT", @values)}}))
    else
      raise "requête inattendue : #{method} #{url}"
    end
  end

  private def sent_values(body : String) : Array(String)
    JSON.parse(body)["records"].as_a.map(&.["value"].as_s)
  end

  private def respond(status : Int32, body : String) : HetznerApi::Cloud::Response
    HetznerApi::Cloud::Response.new(status, body)
  end
end

def build_cloud_client(transport : HetznerApi::Cloud::HttpTransport) : HetznerApi::Cloud::Client
  HetznerApi::Cloud::Client.new(token: CLOUD_TEST_TOKEN, transport: transport)
end

def cloud_error_json(code : String, message : String) : String
  {error: {code: code, message: message}}.to_json
end

def cloud_action_json(status : String = "success", id : Int32 = 1) : String
  error = status == "error" ? {code: "action_failed", message: "Action failed"} : nil
  {
    id: id, command: "add_rrset_records", status: status, progress: 50,
    started: "2016-01-30T23:55:00Z", finished: nil,
    resources: [{id: 42, type: "zone"}], error: error,
  }.to_json
end

def cloud_zone_json(id : Int32, name : String) : String
  {
    id: id, name: name, mode: "primary", status: "ok", ttl: 3600, record_count: 2,
    created: "2016-01-30T23:55:00Z", labels: {} of String => String,
  }.to_json
end

def cloud_rrset_json(name : String, type : String, values : Array(String), ttl : Int32? = nil) : String
  {
    id: "#{name}/#{type}", name: name, type: type, ttl: ttl, zone: 42,
    labels: {} of String => String, protection: {change: false},
    records: values.map { |value| {value: value} },
  }.to_json
end

def cloud_page_json(key : String, items : Array(String), page : Int32, next_page : Int32?) : String
  %({"#{key}":[#{items.join(",")}],"meta":{"pagination":{"page":#{page},"per_page":50,) +
    %("previous_page":null,"next_page":#{next_page.to_json},"last_page":null,"total_entries":null}}})
end
