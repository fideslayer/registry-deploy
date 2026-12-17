# Azure module

Runs the FidesLayer registry in your Azure subscription. Inputs and outputs are documented in `variables.tf` and `outputs.tf`.

## Status

No Azure apply has been tested yet. Validation passes with OpenTofu, and CI checks the module. Watch the first real apply closely. Check the container app revision, the custom domain binding, and the managed certificate state after it runs.

References: [Container Apps custom domains and managed certificates](https://learn.microsoft.com/azure/container-apps/custom-domains-certificates), and the azurerm docs for `azurerm_container_app_custom_domain` and `azurerm_container_app_environment_managed_certificate`.

## What it creates

- A Container Apps environment (Consumption workload profile) and one registry container, image `<registry_image>:<registry_version>`. The image is public, so no pull credentials are needed.
- External ingress with a managed certificate for `domain`, bound with azapi. Health probes on `/health`.
- A PostgreSQL Flexible Server 17 in a delegated subnet, with no public access.
- A Key Vault that holds the database URL and the auth-service API key.
- An Azure Files share mounted at `/artifacts`.
- A virtual network with a Container Apps subnet, a PostgreSQL subnet and a private endpoint subnet.

## Security defaults

- Access model: GitHub-hosted runners reach Key Vault and storage over the public endpoints with OIDC and Azure RBAC. This matches how the GCP and AWS modules use their secret stores.
- Key Vault: RBAC, purge protection, and public access on by default.
- Storage: HTTPS only, TLS 1.2 minimum, no anonymous blob access. Container Apps mounts the Azure Files share with the account key, so the key stays enabled.
- Database: no public access. `require_secure_transport = ON` on the server. The database URL uses `sslmode=require`.
- Database: backups kept 35 days by default. A `CanNotDelete` management lock protects the server.
- Secrets: the generated database password lives only in Terraform state and Key Vault.
- Auth: GitHub OIDC only. Store no cloud keys.

## Private access (opt-in)

Set `public_access = false` to turn off public access on Key Vault and the storage account. The module then creates private endpoints and private DNS zones in its network. With this setting, the Terraform runner must be inside the virtual network for every plan and apply, because plans read the secrets. Use a self-hosted runner in that network. GitHub-hosted runners cannot reach the private endpoints.

## Known limits

- The registry connects to PostgreSQL as the administrator login. A least-privilege database role needs a bootstrap step, so it is tracked as a follow-up issue in `fideslayer/registry-deploy`.
- Destroy: the module sets the custom domain binding to `Disabled` before it deletes the certificate, because Azure refuses to delete a bound certificate. A destroy action in azapi runs only on destroy. If that action fails, unbind the hostname by hand (`az containerapp hostname delete`), then destroy again.
- Changing `domain`: the old binding is set to `Disabled` on the replacement, before the old certificate is deleted. Verify this on the first apply that changes the domain.
- `CanNotDelete` lock: the management lock on the database server and the resource group blocks `tofu destroy`. Remove the lock first, with `az lock delete`, then destroy.

## Deployer permissions

The deployer identity needs Contributor, plus Owner or User Access Administrator. The module creates role assignments, and Contributor alone cannot create them.

## One-time steps

Configure the `azurerm` and `azapi` providers in the calling root. This module declares no provider block.

Set `TF_VAR_auth_service_api_key` in the environment. Never put it in a tfvars file.

Order matters. The verification value appears only after the container app exists, so run in this order:

1. Apply the container app first. From a root that calls this module as `registry`: `tofu apply -target=module.registry.azurerm_container_app.registry`.
2. Create these DNS records:
   - `CNAME <domain>` pointing to the `ingress_fqdn` output.
   - `TXT asuid.<domain>` with the value of the `custom_domain_verification_id` output. Read it with `tofu output -raw custom_domain_verification_id`.
3. Apply the rest of the module: `tofu apply`.
