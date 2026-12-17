require "../../../support/cloud_transport"

describe HetznerApi::Cloud::Endpoints::Zones do
  describe "#get" do
    it "lit une zone par son nom" do
      transport = FakeCloudTransport.new.respond(200, %({"zone":#{cloud_zone_json(42, "example.com")}}))
      zone = build_cloud_client(transport).zones.get("example.com")

      zone.id.should eq(42)
      zone.name.should eq("example.com")
      zone.mode.should eq("primary")
      zone.status.should eq("ok")
      zone.ttl.should eq(3600)
      transport.requests.first.method.should eq("GET")
    end

    it "lit une zone par son identifiant" do
      transport = FakeCloudTransport.new.respond(200, %({"zone":#{cloud_zone_json(42, "example.com")}}))
      build_cloud_client(transport).zones.get(42)
      transport.requests.first.url.should end_with("/v1/zones/42")
    end

    it "refuse un nom qui changerait le chemin de la requête" do
      transport = FakeCloudTransport.new
      client = build_cloud_client(transport)
      {"", ".", ".."}.each do |name|
        expect_raises(ArgumentError) { client.zones.get(name) }
      end
      transport.requests.should be_empty
    end
  end

  describe "#list" do
    it "suit la pagination jusqu'à la dernière page" do
      transport = FakeCloudTransport.new
        .respond(200, cloud_page_json("zones", [cloud_zone_json(1, "a.example"), cloud_zone_json(2, "b.example")], 1, 2))
        .respond(200, cloud_page_json("zones", [cloud_zone_json(3, "c.example")], 2, 3))
        .respond(200, cloud_page_json("zones", [cloud_zone_json(4, "d.example")], 3, nil))
      zones = build_cloud_client(transport).zones.list

      zones.map(&.name).should eq(%w[a.example b.example c.example d.example])
      transport.requests.map { |request| URI.parse(request.url).query }.should eq([
        "page=1&per_page=50", "page=2&per_page=50", "page=3&per_page=50",
      ])
    end

    it "filtre par nom" do
      transport = FakeCloudTransport.new.respond(200, cloud_page_json("zones", [] of String, 1, nil))
      build_cloud_client(transport).zones.list(name: "example.com").should be_empty
      transport.requests.first.url.should contain("name=example.com")
    end

    it "lève une erreur plutôt que de rendre une liste tronquée ou de boucler" do
      no_meta = FakeCloudTransport.new.respond(200, %({"zones":[]}))
      expect_raises(HetznerApi::ApiError, /pagination/) { build_cloud_client(no_meta).zones.list }

      loop_page = FakeCloudTransport.new.respond(200, cloud_page_json("zones", [] of String, 1, 1))
      expect_raises(HetznerApi::ApiError, /pagination/) { build_cloud_client(loop_page).zones.list }
    end

    it "lève l'erreur d'une page intermédiaire" do
      transport = FakeCloudTransport.new
        .respond(200, cloud_page_json("zones", [cloud_zone_json(1, "a.example")], 1, 2))
        .respond(429, cloud_error_json("rate_limit_exceeded", "limit reached"))
      expect_raises(HetznerApi::RateLimited) { build_cloud_client(transport).zones.list }
    end
  end
end
