# Azure module

Runs the FidesLayer registry in your Azure subscription. Inputs and outputs are documented in `variables.tf` and `outputs.tf`.

## What it creates

- A Container Apps environment and one registry container, image `<registry_image>:<registry_version>`. The image is public, so no pull credentials are needed.
- External ingress with a managed certificate for `domain`. Health probes on `/health`.
- A PostgreSQL Flexible Server 17 with private access only.
- A Key Vault that holds the database URL and the auth-service API key.
- An Azure Files share mounted at `/artifacts`.
- A virtual network with a Container Apps subnet and a PostgreSQL subnet.

## Security defaults

- Database: `require_secure_transport = ON`. The database URL uses `sslmode=require`. A precondition fails the plan if it does not.
- Database: backups kept 35 days by default. A `CanNotDelete` management lock protects the server.
- Secrets: the Key Vault uses RBAC and purge protection. The generated database password lives only in Terraform state and Key Vault.
- Auth: GitHub OIDC only. Store no cloud keys.

## One-time steps

Configure the `azurerm` provider in the calling root. This module declares no provider block.

Set `TF_VAR_auth_service_api_key` in the environment. Never put it in a tfvars file.

After the first apply, create these DNS records. Then apply again, so the managed certificate validates:

- `CNAME <domain>` pointing to the `ingress_fqdn` output.
- `TXT asuid.<domain>` with the value of the `custom_domain_verification_id` output. Read it with `tofu output -raw custom_domain_verification_id`.
