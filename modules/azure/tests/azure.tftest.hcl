mock_provider "azurerm" {
  mock_data "azurerm_client_config" {
    defaults = {
      tenant_id = "00000000-0000-0000-0000-000000000000"
    }
  }

  # The provider checks the ID format of Azure resources, so the mocks need real-looking IDs.
  mock_resource "azurerm_virtual_network" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/virtualNetworks/vnet"
    }
  }

  mock_resource "azurerm_subnet" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/virtualNetworks/vnet/subnets/sn"
    }
  }

  mock_resource "azurerm_private_dns_zone" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/privateDnsZones/zone.example.com"
    }
  }

  mock_resource "azurerm_log_analytics_workspace" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.OperationalInsights/workspaces/ws"
    }
  }

  mock_resource "azurerm_postgresql_flexible_server" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.DBforPostgreSQL/flexibleServers/srv"
    }
  }

  mock_resource "azurerm_key_vault" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.KeyVault/vaults/kv"
    }
  }

  mock_resource "azurerm_storage_account" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Storage/storageAccounts/sa"
    }
  }

  mock_resource "azurerm_container_app_environment" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.App/managedEnvironments/env"
    }
  }

  mock_resource "azurerm_container_app" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.App/containerApps/app"
    }
  }

  mock_resource "azurerm_key_vault_secret" {
    defaults = {
      versionless_id = "https://kv.vault.azure.net/secrets/name"
    }
  }

  mock_resource "azurerm_user_assigned_identity" {
    defaults = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id"
      principal_id = "11111111-1111-1111-1111-111111111111"
    }
  }
}

mock_provider "azapi" {}

mock_provider "random" {}

mock_provider "time" {}

variables {
  region               = "westeurope"
  domain               = "registry.example.com"
  registry_version     = "0.1.0"
  auth_service_url     = "https://auth.example.com"
  auth_service_api_key = "test-api-key"
  cors_origin          = "https://app.example.com"
}

run "plan_defaults_are_protected" {
  command = plan

  assert {
    condition     = azurerm_postgresql_flexible_server.registry.public_network_access_enabled == false
    error_message = "PostgreSQL server must not have public network access."
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.registry.backup_retention_days == 35
    error_message = "Backup retention default must be 35 days."
  }

  assert {
    condition     = azurerm_key_vault.registry.rbac_authorization_enabled == true && azurerm_key_vault.registry.purge_protection_enabled == true
    error_message = "Key Vault must use RBAC and purge protection."
  }

  assert {
    condition     = azurerm_storage_account.artifacts.allow_nested_items_to_be_public == false
    error_message = "Storage account must not allow anonymous blob access."
  }

  assert {
    condition     = length(azurerm_private_endpoint.vault) == 0
    error_message = "Private endpoints must exist only when public_access is false."
  }

  assert {
    condition     = azurerm_storage_account.artifacts.min_tls_version == "TLS1_2"
    error_message = "Storage account must require TLS 1.2 or later."
  }

  assert {
    condition     = azurerm_storage_account.artifacts.share_properties[0].retention_policy[0].days == 30
    error_message = "The artifacts share must keep a deleted share for 30 days."
  }

  assert {
    condition     = azurerm_management_lock.artifacts.lock_level == "CanNotDelete"
    error_message = "The artifacts storage account must have a CanNotDelete lock."
  }

  assert {
    condition     = azurerm_management_lock.artifacts.scope == azurerm_storage_account.artifacts.id
    error_message = "The artifacts lock must protect the storage account."
  }

  assert {
    condition     = azurerm_management_lock.postgres.scope == azurerm_postgresql_flexible_server.registry.id
    error_message = "The database lock must protect the database server."
  }
}

run "private_access_turns_off_public_endpoints" {
  command = plan

  variables {
    public_access = false
  }

  assert {
    condition     = azurerm_key_vault.registry.public_network_access_enabled == false
    error_message = "Key Vault must have no public access when public_access is false."
  }

  assert {
    condition     = azurerm_storage_account.artifacts.public_network_access_enabled == false
    error_message = "Storage account must have no public access when public_access is false."
  }

  assert {
    condition     = length(azurerm_private_endpoint.vault) == 1
    error_message = "Key Vault must have a private endpoint when public_access is false."
  }
}

run "database_url_requires_tls" {
  command = apply

  assert {
    condition     = strcontains(azurerm_key_vault_secret.database_url.value, "sslmode=require")
    error_message = "Database URL must require TLS."
  }

  assert {
    condition     = !strcontains(azurerm_key_vault_secret.database_url.value, "sslmode=disable")
    error_message = "Database URL must never disable TLS."
  }

  assert {
    condition     = azurerm_postgresql_flexible_server_configuration.require_secure_transport.value == "ON"
    error_message = "PostgreSQL must refuse plaintext connections."
  }
}
