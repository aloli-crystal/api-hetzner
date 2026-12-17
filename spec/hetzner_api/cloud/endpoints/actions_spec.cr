require "../../../support/cloud_transport"

private def action(status : String) : HetznerApi::Cloud::Endpoints::Action
  HetznerApi::Cloud::Endpoints::Action.from_any(JSON.parse(cloud_action_json(status, 7)))
end

private def action_response(status : String) : String
  %({"action":#{cloud_action_json(status, 7)}})
end

describe HetznerApi::Cloud::Endpoints::Actions do
  describe "#wait" do
    it "interroge /zones/actions/{id} jusqu'au succès" do
      transport = FakeCloudTransport.new
        .respond(200, action_response("running"))
        .respond(200, action_response("success"))
      done = build_cloud_client(transport).actions.wait(action("running"), interval: Time::Span::ZERO)

      done.success?.should be_true
      transport.requests.map(&.url).uniq!.should eq(["https://api.hetzner.cloud/v1/zones/actions/7"])
      transport.requests.size.should eq(2)
    end

    it "ne fait aucune requête si l'action est déjà terminée" do
      transport = FakeCloudTransport.new
      build_cloud_client(transport).actions.wait(action("success")).success?.should be_true
      transport.requests.should be_empty
    end

    it "lève ActionFailed, avec le code de l'API, si l'action échoue" do
      transport = FakeCloudTransport.new.respond(200, action_response("error"))
      error = expect_raises(HetznerApi::Cloud::ActionFailed, /action_failed/) do
        build_cloud_client(transport).actions.wait(action("running"), interval: Time::Span::ZERO)
      end
      error.action.error_code.should eq("action_failed")
      error.should be_a(HetznerApi::Error)
    end

    it "lève ActionTimeout passé le délai" do
      transport = FakeCloudTransport.new
      error = expect_raises(HetznerApi::Cloud::ActionTimeout) do
        build_cloud_client(transport).actions.wait(action("running"), timeout: Time::Span::ZERO)
      end
      error.action.id.should eq(7)
    end
  end
end
