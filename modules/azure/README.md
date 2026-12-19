# Azure module

Runs the FidesLayer registry in your Azure subscription. The registry runs on Azure Container Apps, with its database on PostgreSQL. Inputs and outputs are documented in `variables.tf` and `outputs.tf`.

## Why this design

- The registry stays in your account. Your team owns the data and the keys.
- Secrets go to Key Vault. The registry reads them at start, so no secret sits in a config file.
- Authentication uses GitHub OIDC. No long-lived cloud keys are stored.

## Security defaults

Each setting and its reason are comments next to the code in `main.tf`. The one choice you make is `public_access`. It is on by default so GitHub-hosted runners with OIDC reach Key Vault and the storage account over Azure RBAC, as the GCP and AWS modules do. Set `public_access = false` to turn it off.

Two `CanNotDelete` locks protect registry data: `registry-database-no-delete` on the database server and `registry-artifacts-no-delete` on the artifacts storage account. The artifacts share also keeps a deleted share for 30 days. The locks block deletion outside OpenTofu, such as in the portal or CLI. `tofu destroy` removes them first, then the resources. Remove them by hand before a manual teardown, a share replacement, or a change of `public_access` from false to true. The locks protect the server, the account and the share. They do not stop file deletes inside the share through the storage key.

## Private access (opt-in)

`public_access = false` removes public access from Key Vault and the storage account. The module then uses private endpoints inside its network. With this setting, the Terraform runner must be inside that network for every plan and apply, because plans read the secrets. Use a self-hosted runner in the network. GitHub-hosted runners cannot reach the private endpoints.

## Status

No Azure apply has been tested yet. OpenTofu validation and the module tests pass with mock providers. Watch the first real apply closely. Check the container app revision, the custom domain binding, and the managed certificate state after it runs.

## Before the first apply

- Configure the `azurerm` provider in the calling root. Set the subscription and tenant through the `ARM_*` environment variables.
- Set `TF_VAR_auth_service_api_key` in the environment. Never put it in a tfvars file.
- The deployer needs Contributor, plus Owner or User Access Administrator, because the module creates role assignments.

## Usage

```hcl
module "registry" {
  source = "git::https://github.com/fideslayer/registry-deploy.git//modules/azure?ref=v0.1.0"

  region               = "westeurope"
  domain               = "registry.example.com"
  registry_version     = "0.1.0"
  auth_service_url     = "https://auth.example.com"
  auth_service_api_key = var.auth_service_api_key
  cors_origin          = "https://app.example.com"
}
```

Apply in two steps, because the domain verification value exists only after the container app exists:

1. Apply the container app first: `tofu apply -target=module.registry.azurerm_container_app.registry`.
2. Create a `CNAME` for `domain` to the `ingress_fqdn` output, and a `TXT asuid.<domain>` record with the `custom_domain_verification_id` output. Then run `tofu apply`.

## Known limits

- The registry connects to PostgreSQL as the administrator login. A least-privilege database role needs a bootstrap step, tracked as a follow-up issue in `fideslayer/registry-deploy`.
- Destroy and domain changes unbind the old hostname before the certificate is deleted. If that fails, unbind by hand, then run destroy again.
