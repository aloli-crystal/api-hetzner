module HetznerApi
  module Cloud
    # Longueur maximale, en octets, d'une chaîne d'un enregistrement TXT.
    TXT_STRING_MAX = 255

    # Met un texte brut au format attendu pour la valeur d'un
    # enregistrement TXT : entre guillemets, et découpé en plusieurs
    # chaînes au-delà de 255 octets.
    #
    # L'API identifie un enregistrement par sa valeur : utilisez la même
    # mise en forme pour l'ajouter et pour le retirer.
    #
    # ```
    # HetznerApi::Cloud.txt_value("v=spf1 -all") # => "\"v=spf1 -all\""
    # ```
    def self.txt_value(text : String) : String
      chunks = [""]
      text.each_char do |char|
        chunks << "" if chunks.last.bytesize + char.bytesize > TXT_STRING_MAX
        chunks[-1] += char
      end
      chunks.join(" ") { |chunk| %("#{chunk.gsub(/["\\]/) { |char| "\\#{char}" }}") }
    end
  end
end
