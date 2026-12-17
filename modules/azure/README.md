# Azure module

Runs the FidesLayer registry in your Azure subscription.

Creates:

- Container Apps environment and a single registry container (`min_replicas = max_replicas = 1`). Image: `<registry_image>:<registry_version>`, for example `ghcr.io/fideslayer/registry:0.1.0`. The image tag has no `v` prefix. The module source ref is still the git tag `v0.1.0`.
- Health probes on `/health`, port 8787.
- External ingress with a managed certificate for `domain`.
- PostgreSQL Flexible Server 17. Private access only. TLS required (`require_secure_transport = ON`). 35-day backups by default. `CanNotDelete` management lock.
- Key Vault (RBAC, purge protection). Holds the database URL and the auth-service API key.
- Azure Files share mounted at `/artifacts`.
- Virtual network with a Container Apps subnet and a PostgreSQL subnet.

## Caller setup

Configure the `azurerm` provider in the calling root. This module declares no provider block.

```hcl
provider "azurerm" {
  features {}
}
```

Authenticate with GitHub OIDC. Do not store cloud keys.

## Custom domain

Apply in two steps.

1. Apply the module. Create these DNS records:
   - `CNAME <domain>` pointing to `ingress_fqdn`.
   - `TXT asuid.<domain>` with the value of `custom_domain_verification_id`.
2. Wait until the managed certificate validates. Then apply again.

## Inputs

| Name | Type | Default | Description |
|------|------|---------|-------------|
| `region` | string | none | Azure region, for example `westeurope`. |
| `domain` | string | none | Public hostname of the registry. |
| `registry_version` | string | none | SemVer without `v`, for example `0.1.0`. |
| `registry_image` | string | `ghcr.io/fideslayer/registry` | Image repository without tag. |
| `registry_pull_username` | string | `null` | GitHub user that owns `registry_pull_token`. Required with the token. |
| `registry_pull_token` | string (sensitive) | `null` | GHCR pull token. Needed only while the image is private. Set with `TF_VAR_registry_pull_token`. |
| `auth_service_url` | string | none | Auth-service base URL. Also the expected token issuer. |
| `auth_service_api_key` | string (sensitive) | none | Auth-service API key. Stored in Key Vault. Set with `TF_VAR_auth_service_api_key`. |
| `scoped_token_jwks_url` | string | `""` | JWKS URL for scoped tokens. Empty disables the check. |
| `cors_origin` | string | none | Web app origin allowed by CORS. |
| `name_prefix` | string | `flreg` | 3 to 8 lowercase letters or digits. |
| `tags` | map(string) | `{}` | Tags for resources that support them. |
| `postgres_sku_name` | string | `GP_Standard_D2ds_v5` | PostgreSQL SKU. |
| `postgres_storage_mb` | number | `32768` | PostgreSQL storage in MB. |
| `backup_retention_days` | number | `35` | Backup retention, 7 to 35 days. |
| `container_cpu` | number | `0.5` | vCPU for the registry container. |
| `container_memory` | string | `1Gi` | Memory for the registry container. |
| `artifacts_share_quota_gb` | number | `100` | Quota of the artifacts file share. |

## Outputs

| Name | Description |
|------|-------------|
| `ingress_fqdn` | Azure hostname. Target of the `domain` CNAME. |
| `custom_domain_verification_id` | Value of the `asuid.<domain>` TXT record. |
| `registry_url` | Public https URL. Equals `API_BASE_URL`. |
| `database_fqdn` | Private PostgreSQL hostname. |
| `key_vault_name` | Key Vault that holds the secrets. |
| `resource_group_name` | Resource group of all module resources. |

## Secrets

The module stores no secret in code. Terraform state holds the generated database password, the artifacts share key and the values you pass in. Use a remote state backend with encryption and restricted access.

## TLS

`API_DATABASE_URL` uses `sslmode=require`. A `check` block in `main.tf` fails the plan if the URL contains `sslmode=disable`.
