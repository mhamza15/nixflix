{
  pkgs,
  lib,
  evalConfig,
  assertTest,
  check,
  ...
}:
{
  profilarr-service-generation =
    let
      config = evalConfig [
        {
          nixflix = {
            enable = true;
            profilarr = {
              enable = true;
              apiKey = "0123456789abcdef0123456789abcdef";
              connectors.Radarr = {
                type = "radarr";
                url = "http://127.0.0.1:7878";
                apiKey = "radarr-secret";
                sync = {
                  mediaManagement = {
                    database = "Dictionarry";
                    naming = "Radarr";
                    qualityDefinitions = "Radarr";
                    mediaSettings = "Radarr";
                  };
                  delayProfile = {
                    database = "Dictionarry";
                    profile = "Radarr";
                  };
                  qualityProfiles = [
                    {
                      database = "Dictionarry";
                      profile = "2160p Remux";
                    }
                  ];
                };
              };
            };
          };
        }
      ];
      generated = config.config;
      container = generated.virtualisation.oci-containers.containers.profilarr;
      databasesService = generated.systemd.services.profilarr-databases;
      connectorsService = generated.systemd.services.profilarr-connectors;
      hasExpectedDatabases =
        generated.nixflix.profilarr.databases == [
          {
            name = "Dictionarry";
            repositoryUrl = "https://github.com/Dictionarry-Hub/database";
            syncStrategy = 60;
            autoPull = true;
            conflictStrategy = "override";
          }
          {
            name = "trash-pcd";
            repositoryUrl = "https://github.com/Dictionarry-Hub/trash-pcd";
            syncStrategy = 1440;
            autoPull = true;
            conflictStrategy = "override";
          }
        ];
      hasExpectedService =
        container.image == "ghcr.io/dictionarry-hub/profilarr:2.2.0"
        && container.ports == [ "0.0.0.0:6868:6868" ]
        && databasesService.wantedBy == [ "multi-user.target" ];
      hasExpectedSyncConfig =
        lib.hasInfix "INSERT INTO arr_sync_media_management" connectorsService.script
        && lib.hasInfix "INSERT INTO arr_sync_delay_profiles_config" connectorsService.script
        && lib.hasInfix "INSERT INTO arr_sync_quality_profiles" connectorsService.script
        && lib.hasInfix "SELECT id, 'on_pull'" connectorsService.script
        && lib.hasInfix "WHERE name = 'Dictionarry'" connectorsService.script
        && lib.hasInfix "2160p Remux" connectorsService.script;
      # The entrypoint chowns /config to PUID:PGID, so the data directory must
      # be owned by the profilarr user and the ids must come from it too.
      dataDir = generated.systemd.tmpfiles.settings."10-profilarr"."/var/lib/profilarr".d;
      containerUnit = generated.systemd.services.${container.serviceName};
      hasExpectedOwnership =
        dataDir.user == "profilarr"
        && dataDir.group == "profilarr"
        && generated.users.users.profilarr.isSystemUser
        && generated.users.users.profilarr.group == "profilarr"
        && generated.users.groups ? profilarr
        && !(container.environment ? PUID)
        && !(container.environment ? PGID)
        && lib.hasInfix "id -u profilarr" containerUnit.preStart
        && lib.hasInfix "id -g profilarr" containerUnit.preStart;
    in
    assertTest "profilarr-service-generation" (
      hasExpectedDatabases && hasExpectedService && hasExpectedSyncConfig && hasExpectedOwnership
    );

  profilarr-derived-connectors =
    let
      config = evalConfig [
        {
          nixflix = {
            enable = true;
            externalProxy = {
              enable = true;
              domain = "example.com";
              tls = true;
            };
            radarr = {
              enable = true;
              config.apiKey._secret = "/run/secrets/radarr-api";
            };
            sonarr-anime = {
              enable = true;
              config.apiKey._secret = "/run/secrets/sonarr-anime-api";
            };
            profilarr = {
              enable = true;
              apiKey = "0123456789abcdef0123456789abcdef";
              connectors = {
                Radarr.sync = null;
                "Sonarr Anime".libraryRefreshInterval = 30;
                Remote = {
                  type = "sonarr";
                  url = "http://sonarr.remote:8989";
                  apiKey = "remote-secret";
                };
              };
            };
          };
        }
      ];
      inherit (config.config.nixflix.profilarr) connectors;
      script = config.config.systemd.services.profilarr-connectors.script;
    in
    pkgs.runCommand "unit-test-profilarr-derived-connectors" { } ''
      ${check "Radarr derives type, url and apiKey from nixflix.radarr" (
        connectors.Radarr.type == "radarr"
        && connectors.Radarr.url == "http://127.0.0.1:7878"
        && connectors.Radarr.apiKey._secret == "/run/secrets/radarr-api"
      )}
      ${check "Radarr derives an https externalUrl from the external proxy" (
        connectors.Radarr.externalUrl == "https://radarr.example.com"
      )}
      ${check "Sonarr Anime derives from nixflix.sonarr-anime and keeps the user field" (
        connectors."Sonarr Anime".type == "sonarr"
        && connectors."Sonarr Anime".url == "http://127.0.0.1:8990"
        && connectors."Sonarr Anime".libraryRefreshInterval == 30
      )}
      ${check "the attribute name becomes the connector name" (
        connectors."Sonarr Anime".name == "Sonarr Anime" && lib.hasInfix "'Sonarr Anime'" script
      )}
      ${check "a connector with an unknown name takes the user values" (
        connectors.Remote.url == "http://sonarr.remote:8989" && connectors.Remote.externalUrl == null
      )}
      ${check "a disabled service is not offered as a connector" (!(connectors ? Sonarr))}
      echo 'PASS: profilarr-derived-connectors' > $out
    '';

  profilarr-notifications =
    let
      config = evalConfig [
        {
          nixflix = {
            enable = true;
            profilarr = {
              enable = true;
              apiKey = "0123456789abcdef0123456789abcdef";
              notifications = {
                Discord = {
                  type = "discord";
                  config = {
                    webhook_url._secret = "/run/secrets/discord-webhook";
                    username = "Profilarr";
                    enable_mentions = false;
                  };
                  events = [
                    "arr.sync.failed"
                    "backup.failed"
                  ];
                };
                Ops = {
                  type = "ntfy";
                  config = {
                    server_url = "https://ntfy.example";
                    topic = "profilarr";
                  };
                };
              };
            };
          };
        }
      ];
      service = config.config.systemd.services.profilarr-notifications;
    in
    pkgs.runCommand "unit-test-profilarr-notifications" { } ''
      ${check "stops the container before touching the database" (
        lib.hasInfix "systemctl stop" service.script
      )}
      ${check "upserts the discord row under a nixflix id" (
        lib.hasInfix "'nixflix-Discord'" service.script && lib.hasInfix "'discord'" service.script
      )}
      ${check "reads the webhook secret from its file" (
        lib.hasInfix "readfile('/run/secrets/discord-webhook')" service.script
        && !lib.hasInfix "_secret" service.script
      )}
      ${check "serialises a boolean config value as JSON" (
        lib.hasInfix "'enable_mentions', json('false')" service.script
      )}
      ${check "stores the selected events" (
        lib.hasInfix ''["arr.sync.failed","backup.failed"]'' service.script
      )}
      ${check "a service without events subscribes to every event" (
        lib.hasInfix ''"announcement.new"'' service.script
        && lib.hasInfix ''"upgrade.success"'' service.script
      )}
      ${check "removes nixflix rows that are no longer declared" (
        lib.hasInfix "DELETE FROM notification_services" service.script
        && lib.hasInfix "LIKE 'nixflix-%'" service.script
      )}
      echo 'PASS: profilarr-notifications' > $out
    '';
}
