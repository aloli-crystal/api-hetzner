require "./hetzner_api/version"
require "./hetzner_api/errors"
require "./hetzner_api/endpoints/servers"
require "./hetzner_api/endpoints/ssh_keys"
require "./hetzner_api/endpoints/boot"
require "./hetzner_api/endpoints/reset"
require "./hetzner_api/endpoints/rdns"
require "./hetzner_api/client"
require "./hetzner_api/cloud/client"

# HetznerApi — client Crystal pur (stdlib uniquement) pour deux API
# de Hetzner, avec deux clients distincts :
#
# * `HetznerApi::Client` — API Hetzner Robot Webservice
#   (https://robot-ws.your-server.de), pour *les serveurs dédiés
#   bare-metal classiques* (mensuels, gammes EX/AX/SX).
# * `HetznerApi::Cloud::Client` — API Hetzner Cloud
#   (https://api.hetzner.cloud/v1), pour *la gestion du DNS
#   uniquement* (zones et rrsets).
#
# Ne sont PAS couverts :
#
# * le reste de l'API Hetzner Cloud (VPS, réseaux, volumes…) ;
# * l'ancienne API DNS Console (`dns.hetzner.com/api`), remplacée par
#   l'API Hetzner Cloud.
#
# == API Robot
#
# Couvre le strict nécessaire au flow beryl :
#
# * `client.servers`   — lister / lire les serveurs du compte.
# * `client.ssh_keys`  — CRUD des clés SSH (identifiant = fingerprint
#                        MD5 colon-separated). `ensure(name, pubkey)`
#                        idempotent.
# * `client.boot`      — bascule en rescue Linux (one-shot).
#                        Retour disque automatique au reboot suivant
#                        (pas d'équivalent `boot_normal` Dedibox).
# * `client.reset`     — reboot bare-metal (sw/hw/man/power/power_long).
# * `client.rdns`      — reverse DNS par IP, idempotent (POST upsert).
#
# Authentification : *HTTP Basic* via un *web service user* dédié
# créé dans le panel Robot (Settings → Web service and app
# settings). Distinct du compte Robot principal.
#
# ATTENTION lockout : 3 échecs d'auth depuis une même IP source
# bloquent cette IP pendant 10 minutes. Le shard ne fait PAS de
# retry automatique sur 401.
#
# ```
# require "hetzner-api"
#
# client = HetznerApi::Client.new(
#   username: ENV["HETZNER_WS_USER"],
#   password: ENV["HETZNER_WS_PASSWORD"],
# )
#
# # Liste des serveurs
# client.servers.list.each do |s|
#   puts "##{s.server_number}  #{s.server_ip}  #{s.product}"
# end
#
# # Inscrire une clé SSH (idempotent — pas d'erreur si déjà là)
# key = client.ssh_keys.ensure(
#   name: "admin@initech.example",
#   public_key: File.read(ENV["HOME"] + "/.ssh/id_ed25519.pub"),
# )
#
# # Activer le rescue Linux avec auth par clé
# client.boot.activate_rescue(
#   server_number: 321,
#   authorized_keys: [key.fingerprint],
# )
#
# # Trigger le hardware reset → boot dans le rescue
# client.reset.execute(server_number: 321, type: HetznerApi::Endpoints::ResetType::HW)
#
# # Plus tard, après l'install FreeBSD : reboot disque
# # (le rescue one-shot est désactivé automatiquement)
# client.reset.execute(server_number: 321, type: HetznerApi::Endpoints::ResetType::HW)
#
# # Poser le reverse DNS
# client.rdns.set(ip: "1.2.3.4", ptr: "myhost.initech.example")
# ```
#
# == API Cloud (DNS)
#
# * `client.zones`   — lister les zones, en lire une par nom ou id.
# * `client.rrsets`  — lister, lire et créer les rrsets ; ajouter,
#                      remplacer ou retirer des enregistrements.
# * `client.actions` — attendre la fin d'une écriture (asynchrone).
#
# Authentification : jeton *Bearer* créé dans la Hetzner Console.
#
# ```
# dns = HetznerApi::Cloud::Client.new(token: ENV["HCLOUD_TOKEN"])
#
# # Ajouter une valeur TXT sans perdre les autres
# value = HetznerApi::Cloud.txt_value("condensé")
# action = dns.rrsets.add_records("example.com", "_acme-challenge", "TXT", [value])
# dns.actions.wait(action)
# ```
module HetznerApi
end
