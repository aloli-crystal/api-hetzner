require "../../../support/cloud_transport"

private RRSET_URL = "https://api.hetzner.cloud/v1/zones/example.com/rrsets/_acme-challenge/TXT"

private def action_response : String
  %({"action":#{cloud_action_json("running")}})
end

describe HetznerApi::Cloud::Endpoints::Rrsets do
  describe "#list" do
    it "filtre par nom et type, et suit la pagination" do
      transport = FakeCloudTransport.new
        .respond(200, cloud_page_json("rrsets", [cloud_rrset_json("www", "A", ["198.51.100.1"], 300)], 1, 2))
        .respond(200, cloud_page_json("rrsets", [cloud_rrset_json("www", "AAAA", ["2001:db8::1"])], 2, nil))
      rrsets = build_cloud_client(transport).rrsets.list("example.com", name: "@", type: "A")

      rrsets.map(&.id).should eq(%w[www/A www/AAAA])
      rrsets.map(&.ttl).should eq([300, nil])
      url = URI.parse(transport.requests.first.url)
      url.path.should eq("/v1/zones/example.com/rrsets")
      url.query_params["name"].should eq("@")
      url.query_params["type"].should eq("A")
      URI.parse(transport.requests.last.url).query_params["page"].should eq("2")
    end
  end

  describe "#get" do
    it "lit un rrset par son nom et son type" do
      body = %({"rrset":#{cloud_rrset_json("_acme-challenge", "TXT", [%("un"), %("deux")])}})
      transport = FakeCloudTransport.new.respond(200, body)
      rrset = build_cloud_client(transport).rrsets.get("example.com", "_acme-challenge", "TXT")

      rrset.zone.should eq(42)
      rrset.values.should eq([%("un"), %("deux")])
      transport.requests.first.url.should eq(RRSET_URL)
    end

    it "garde @ et * tels quels et encode le reste du segment" do
      transport = FakeCloudTransport.new
      client = build_cloud_client(transport)
      {"@" => "@", "*" => "*", "*.www" => "*.www", "a/b?c%40" => "a%2Fb%3Fc%2540"}.each do |name, segment|
        transport.respond(200, %({"rrset":#{cloud_rrset_json(name, "A", ["198.51.100.1"])}}))
        client.rrsets.get("example.com", name, "A")
        transport.requests.last.url.should end_with("/zones/example.com/rrsets/#{segment}/A")
      end
    end

    it "lève NotFound si le rrset n'existe pas" do
      transport = FakeCloudTransport.new.respond(404, cloud_error_json("not_found", "rrset not found"))
      expect_raises(HetznerApi::NotFound) do
        build_cloud_client(transport).rrsets.get("example.com", "absent", "TXT")
      end
    end
  end

  describe "#create" do
    it "crée un rrset et rend le rrset et l'action" do
      body = %({"rrset":#{cloud_rrset_json("www", "A", ["198.51.100.1"], 300)},"action":#{cloud_action_json("running", 7)}})
      transport = FakeCloudTransport.new.respond(201, body)
      rrset, action = build_cloud_client(transport).rrsets.create("example.com", "www", "A", ["198.51.100.1"], ttl: 300)

      rrset.ttl.should eq(300)
      action.id.should eq(7)
      action.running?.should be_true
      request = transport.requests.first
      request.method.should eq("POST")
      request.url.should end_with("/v1/zones/example.com/rrsets")
      request.headers["Content-Type"].should eq("application/json")
      request.json.should eq(JSON.parse(%({"name":"www","type":"A","ttl":300,"records":[{"value":"198.51.100.1"}]})))
    end

    it "lève ApiError si la réponse est incomplète" do
      transport = FakeCloudTransport.new.respond(201, %({"rrset":#{cloud_rrset_json("www", "A", ["198.51.100.1"])}}))
      expect_raises(HetznerApi::ApiError, /action/) do
        build_cloud_client(transport).rrsets.create("example.com", "www", "A", ["198.51.100.1"])
      end
    end
  end

  describe "#add_records" do
    it "n'envoie que la valeur ajoutée, à l'action add_records" do
      transport = FakeCloudTransport.new.respond(201, action_response)
      build_cloud_client(transport).rrsets.add_records("example.com", "_acme-challenge", "TXT", [%("deux")], ttl: 60)

      transport.requests.size.should eq(1)
      request = transport.requests.first
      request.method.should eq("POST")
      request.url.should eq("#{RRSET_URL}/actions/add_records")
      request.json.should eq(JSON.parse(%({"ttl":60,"records":[{"value":"\\"deux\\""}]})))
    end

    it "omet ttl s'il n'est pas donné, et transmet un commentaire" do
      transport = FakeCloudTransport.new.respond(201, action_response)
      record = HetznerApi::Cloud::Endpoints::Record.new("198.51.100.1", comment: "serveur web")
      build_cloud_client(transport).rrsets.add_records("example.com", "www", "A", [record])

      transport.requests.first.json.should eq(
        JSON.parse(%({"records":[{"value":"198.51.100.1","comment":"serveur web"}]}))
      )
    end
  end

  describe "#set_records" do
    it "remplace les valeurs par l'action set_records" do
      transport = FakeCloudTransport.new.respond(201, action_response)
      build_cloud_client(transport).rrsets.set_records("example.com", "_acme-challenge", "TXT", [%("trois")])

      request = transport.requests.first
      request.url.should eq("#{RRSET_URL}/actions/set_records")
      request.json.should eq(JSON.parse(%({"records":[{"value":"\\"trois\\""}]})))
    end
  end

  describe "#change_ttl" do
    it "envoie le TTL, et null pour revenir à celui de la zone" do
      transport = FakeCloudTransport.new.respond(201, action_response).respond(201, action_response)
      rrsets = build_cloud_client(transport).rrsets
      rrsets.change_ttl("example.com", "_acme-challenge", "TXT", 60)
      rrsets.change_ttl("example.com", "_acme-challenge", "TXT", nil)

      transport.requests.map(&.method).should eq(["POST", "POST"])
      transport.requests.map(&.url).uniq.should eq(["#{RRSET_URL}/actions/change_ttl"])
      transport.requests.map(&.json).should eq([JSON.parse(%({"ttl":60})), JSON.parse(%({"ttl":null}))])
    end
  end

  describe "#remove_records" do
    it "n'envoie que la valeur retirée, à l'action remove_records" do
      transport = FakeCloudTransport.new.respond(201, action_response)
      build_cloud_client(transport).rrsets.remove_records("example.com", "_acme-challenge", "TXT", [%("un")])

      request = transport.requests.first
      request.url.should eq("#{RRSET_URL}/actions/remove_records")
      request.json.should eq(JSON.parse(%({"records":[{"value":"\\"un\\""}]})))
    end
  end

  it "certificat wildcard et apex : deux TXT sur _acme-challenge, puis retrait un par un" do
    server = FakeRrsetServer.new
    rrsets = build_cloud_client(server).rrsets
    apex = HetznerApi::Cloud.txt_value("condense-apex")
    wildcard = HetznerApi::Cloud.txt_value("condense-wildcard")

    # Le rrset n'existe pas encore : l'ajout le crée.
    expect_raises(HetznerApi::NotFound) { rrsets.get("example.com", "_acme-challenge", "TXT") }
    rrsets.add_records("example.com", "_acme-challenge", "TXT", [apex])
    rrsets.get("example.com", "_acme-challenge", "TXT").values.should eq([apex])

    # La seconde valeur s'ajoute sans effacer la première.
    rrsets.add_records("example.com", "_acme-challenge", "TXT", [wildcard])
    rrsets.get("example.com", "_acme-challenge", "TXT").values.should eq([apex, wildcard])

    # Retirer l'une laisse l'autre ; retirer la dernière supprime le rrset.
    rrsets.remove_records("example.com", "_acme-challenge", "TXT", [apex])
    rrsets.get("example.com", "_acme-challenge", "TXT").values.should eq([wildcard])
    rrsets.remove_records("example.com", "_acme-challenge", "TXT", [wildcard])
    expect_raises(HetznerApi::NotFound) { rrsets.get("example.com", "_acme-challenge", "TXT") }

    server.calls.should_not contain("POST set_records")
  end
end
