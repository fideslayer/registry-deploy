# Azure module

Runs the FidesLayer registry in your Azure subscription. Inputs and outputs are documented in `variables.tf` and `outputs.tf`.

## Status

No Azure apply has been tested yet. Validation passes with OpenTofu, and CI checks the module. Watch the first real apply closely. Check the container app revision, the custom domain binding, and the managed certificate state after it runs.

References: [Container Apps custom domains and managed certificates](https://learn.microsoft.com/azure/container-apps/custom-domains-certificates), and the azurerm docs for `azurerm_container_app_custom_domain` and `azurerm_container_app_environment_managed_certificate`.

## What it creates

- A Container Apps environment and one registry container, image `<registry_image>:<registry_version>`. The image is public, so no pull credentials are needed.
- External ingress with a managed certificate for `domain`. Health probes on `/health`.
- A PostgreSQL Flexible Server 17 with private access only.
- A Key Vault that holds the database URL and the auth-service API key.
- An Azure Files share mounted at `/artifacts`.
- A virtual network with a Container Apps subnet, a PostgreSQL subnet and a private endpoint subnet.

## Security defaults

- Network: Key Vault and the artifacts storage account have public access off. Both use private endpoints and private DNS zones in the module network. Set `public_access = true` only to opt in to public access.
- Database: `require_secure_transport = ON`. The database URL uses `sslmode=require`. A precondition stops the apply if it does not.
- Database: backups kept 35 days by default. A `CanNotDelete` management lock protects the server.
- Secrets: the Key Vault uses RBAC and purge protection. The generated database password lives only in Terraform state and Key Vault.
- Auth: GitHub OIDC only. Store no cloud keys.

## Known limits

- The registry connects to PostgreSQL as the administrator login. A least-privilege database role needs a bootstrap step, so it is tracked as a follow-up issue in `fideslayer/registry-deploy`.
- With `public_access = false`, the Terraform runner must reach the virtual network to write secrets. A runner outside the network fails at the secret writes. Use a runner inside the network, or opt in with `public_access = true`.

## One-time steps

Configure the `azurerm` provider in the calling root. This module declares no provider block.

Set `TF_VAR_auth_service_api_key` in the environment. Never put it in a tfvars file.

The domain needs DNS before the certificate validates. The verification value appears only after the container app exists, so run in this order:

1. Apply the container app first. From a root that calls this module as `registry`: `tofu apply -target=module.registry.azurerm_container_app.registry`.
2. Create these DNS records:
   - `CNAME <domain>` pointing to the `ingress_fqdn` output.
   - `TXT asuid.<domain>` with the value of the `custom_domain_verification_id` output. Read it with `tofu output -raw custom_domain_verification_id`.
3. Apply the rest of the module: `tofu apply`.
