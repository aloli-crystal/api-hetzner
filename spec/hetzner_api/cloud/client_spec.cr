require "../../support/cloud_transport"

private def get_zone_error(status : Int32, body : String, type : T.class, headers = HTTP::Headers.new) : T forall T
  transport = FakeCloudTransport.new.respond(status, body, headers)
  client = build_cloud_client(transport)
  error = expect_raises(T) { client.zones.get("example.com") }
  error.message.to_s.should_not contain(CLOUD_TEST_TOKEN)
  error.inspect_with_backtrace.should_not contain(CLOUD_TEST_TOKEN)
  error
end

describe HetznerApi::Cloud::Client do
  it "envoie le jeton en Bearer à api.hetzner.cloud/v1" do
    transport = FakeCloudTransport.new.respond(200, %({"zone":#{cloud_zone_json(42, "example.com")}}))
    build_cloud_client(transport).zones.get("example.com")

    request = transport.requests.first
    request.url.should eq("https://api.hetzner.cloud/v1/zones/example.com")
    request.headers["Authorization"].should eq("Bearer #{CLOUD_TEST_TOKEN}")
  end

  it "refuse un jeton vide" do
    expect_raises(ArgumentError) { HetznerApi::Cloud::Client.new(token: " ") }
  end

  describe "secret du jeton" do
    it "n'apparaît ni dans inspect, ni dans to_s, ni dans pretty_inspect" do
      client = build_cloud_client(FakeCloudTransport.new)
      {client, client.zones, client.rrsets, client.actions}.each do |object|
        object.inspect.should_not contain(CLOUD_TEST_TOKEN)
        object.to_s.should_not contain(CLOUD_TEST_TOKEN)
        object.pretty_inspect.should_not contain(CLOUD_TEST_TOKEN)
      end
    end

    it "est masqué si l'API le renvoie dans son message d'erreur" do
      body = cloud_error_json("unauthorized", "unknown token #{CLOUD_TEST_TOKEN}")
      error = get_zone_error(401, body, HetznerApi::AuthenticationError)
      error.message.to_s.should contain("[jeton masqué]")
    end
  end

  describe "erreurs typées" do
    it "401 → AuthenticationError, avec le code et le message de l'API" do
      error = get_zone_error(401, cloud_error_json("unauthorized", "unable to authenticate"), HetznerApi::AuthenticationError)
      error.message.should eq("Hetzner Cloud GET /zones/example.com → HTTP 401 (unauthorized) : unable to authenticate")
    end

    it "404 → NotFound" do
      get_zone_error(404, cloud_error_json("not_found", "zone not found"), HetznerApi::NotFound)
    end

    it "409 → Conflict" do
      error = get_zone_error(409, cloud_error_json("uniqueness_error", "rrset already exists"), HetznerApi::Conflict)
      error.message.to_s.should contain("uniqueness_error")
    end

    it "429 → RateLimited, avec les en-têtes RateLimit-*" do
      headers = HTTP::Headers{
        "RateLimit-Limit"     => "3600",
        "RateLimit-Remaining" => "0",
        "RateLimit-Reset"     => "1797500000",
      }
      error = get_zone_error(429, cloud_error_json("rate_limit_exceeded", "limit reached"), HetznerApi::Cloud::RateLimited, headers)
      error.should be_a(HetznerApi::RateLimited)
      error.max_request.should eq(3600)
      error.interval.should eq(3600)
      error.remaining.should eq(0)
      error.reset_at.should eq(Time.unix(1_797_500_000))
    end

    it "429 sans en-tête → RateLimited sans détail" do
      error = get_zone_error(429, "", HetznerApi::Cloud::RateLimited)
      error.max_request.should be_nil
      error.interval.should be_nil
      error.reset_at.should be_nil
    end

    it "403 maintenance et 503 → MaintenanceMode" do
      get_zone_error(403, cloud_error_json("maintenance", "maintenance"), HetznerApi::MaintenanceMode)
      get_zone_error(503, cloud_error_json("unavailable", "unavailable"), HetznerApi::MaintenanceMode)
    end

    it "autre erreur → ApiError avec http_status et error_code" do
      error = get_zone_error(422, cloud_error_json("incorrect_zone_mode", "not supported"), HetznerApi::ApiError)
      error.http_status.should eq(422)
      error.error_code.should eq("incorrect_zone_mode")
    end

    it "corps d'erreur non JSON → ApiError, sans recopier le corps" do
      error = get_zone_error(502, "<html>#{CLOUD_TEST_TOKEN}</html>", HetznerApi::ApiError)
      error.http_status.should eq(502)
      error.error_code.should be_nil
      error.message.to_s.should_not contain("html")
    end

    it "JSON d'erreur de forme inattendue → ApiError" do
      get_zone_error(500, "[]", HetznerApi::ApiError)
      get_zone_error(500, %({"error":"panne"}), HetznerApi::ApiError)
    end

    it "succès au corps vide, non JSON ou incomplet → ApiError" do
      get_zone_error(200, "", HetznerApi::ApiError)
      get_zone_error(200, "<html>", HetznerApi::ApiError)
      get_zone_error(200, "{}", HetznerApi::ApiError)
    end
  end
end
