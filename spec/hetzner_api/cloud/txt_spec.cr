require "../../support/cloud_transport"

describe "HetznerApi::Cloud.txt_value" do
  it "met la valeur entre guillemets" do
    HetznerApi::Cloud.txt_value("v=spf1 -all").should eq(%("v=spf1 -all"))
    HetznerApi::Cloud.txt_value("").should eq(%(""))
  end

  it "échappe les guillemets et les barres obliques inverses" do
    HetznerApi::Cloud.txt_value(%(a"b\\c)).should eq(%("a\\"b\\\\c"))
  end

  it "découpe en chaînes de 255 octets au plus, sans couper un caractère" do
    HetznerApi::Cloud.txt_value("a" * 255).should eq(%("#{"a" * 255}"))
    HetznerApi::Cloud.txt_value("a" * 256).should eq(%("#{"a" * 255}" "a"))
    HetznerApi::Cloud.txt_value("a" * 254 + "é").should eq(%("#{"a" * 254}" "é"))
  end
end
