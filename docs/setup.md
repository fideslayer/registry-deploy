# Setup

Five steps. Your cloud account runs the registry. FidesLayer maintains the modules. You approve update pull requests.

## What gets created

One registry deployment in your cloud account: a container service, a managed database, object storage for state and logs, a public endpoint on your domain, and the identity and network rules they need. The exact resource list comes with the first module release (`modules/<cloud>/`).

Cost: nothing here is measured yet. Each cloud bills these components. Estimate them with the provider calculator for your region and size:

- **AWS** (`modules/aws`): NAT gateway (hourly and per GB processed), Application Load Balancer (hourly and capacity units), RDS PostgreSQL instance (`db_instance_class`), RDS storage and backups, Fargate vCPU and memory for the running task, EFS storage, S3 storage for ALB access logs, Secrets Manager secrets, CloudWatch Logs, data transfer out. Calculator: https://calculator.aws/
- **GCP** (`modules/gcp`, open PR): Cloud Run, Cloud SQL for PostgreSQL, Secret Manager, Artifact Registry, VPC connector or egress. Calculator: https://cloud.google.com/products/calculator
- **Azure** (`modules/azure`, open PR): Container Apps, PostgreSQL Flexible Server, Key Vault, Azure Files, virtual network. Calculator: https://azure.microsoft.com/pricing/calculator/

## Step 1. Use this template

Click **Use this template**, then create your repository. Copy only this repository. Do not fork it, so your copy stays private to you.

Keep only your cloud's folder. Delete the other two folders under `clouds/`. For example, a GCP customer keeps `clouds/gcp/` and deletes `clouds/aws/` and `clouds/azure/`.

## Step 2. Create OIDC trust in your cloud

GitHub Actions logs in to your cloud with a short-lived OIDC token. No cloud keys are stored in GitHub. The workflows use OpenTofu (`tofu`). Run the command block for your cloud. Replace the uppercase placeholders.

Trust is limited to one repository: `OWNER/REPO` is your copy.

### GCP

```sh
gcloud iam workload-identity-pools create github --location=global --project=PROJECT_ID
gcloud iam workload-identity-pools providers create-oidc github-provider \
  --location=global --workload-identity-pool=github --project=PROJECT_ID \
  --issuer-uri=https://token.actions.githubusercontent.com \
  --attribute-mapping="google.subject=assertion.sub,attribute.repository=assertion.repository" \
  --attribute-condition="assertion.repository=='OWNER/REPO'"
gcloud iam service-accounts create registry-deploy --project=PROJECT_ID
gcloud iam service-accounts add-iam-policy-binding \
  registry-deploy@PROJECT_ID.iam.gserviceaccount.com --project=PROJECT_ID \
  --role=roles/iam.workloadIdentityUser \
  --member="principalSet://iam.googleapis.com/projects/PROJECT_NUMBER/locations/global/workloadIdentityPools/github/attribute.repository/OWNER/REPO"
```

Grant the service account the roles listed in the module README. Then note the provider name (`projects/PROJECT_NUMBER/locations/global/workloadIdentityPools/github/providers/github-provider`).

### AWS

```sh
aws iam create-open-id-connect-provider \
  --url https://token.actions.githubusercontent.com \
  --client-id-list sts.amazonaws.com
```

Create `trust.json`. It allows only your repository:

```json
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Principal": { "Federated": "arn:aws:iam::ACCOUNT_ID:oidc-provider/token.actions.githubusercontent.com" },
    "Action": "sts:AssumeRoleWithWebIdentity",
    "Condition": {
      "StringEquals": { "token.actions.githubusercontent.com:aud": "sts.amazonaws.com" },
      "StringLike": { "token.actions.githubusercontent.com:sub": "repo:OWNER/REPO:*" }
    }
  }]
}
```

```sh
aws iam create-role --role-name registry-deploy --assume-role-policy-document file://trust.json
```

Attach the permissions listed in the module README to the role. Note the role ARN.

### Azure

```sh
az ad app create --display-name registry-deploy --query appId -o tsv
az ad sp create --id APP_ID
az ad app federated-credential create --id APP_ID --parameters \
  '{"name":"github-main","issuer":"https://token.actions.githubusercontent.com","subject":"repo:OWNER/REPO:ref:refs/heads/main","audiences":["api://AzureADTokenExchange"]}'
az ad app federated-credential create --id APP_ID --parameters \
  '{"name":"github-pr","issuer":"https://token.actions.githubusercontent.com","subject":"repo:OWNER/REPO:pull_request","audiences":["api://AzureADTokenExchange"]}'
az role assignment create --assignee APP_ID --role Contributor --scope /subscriptions/SUBSCRIPTION_ID
```

Note the client ID (`APP_ID`), tenant ID and subscription ID.

### Remote state bucket

Create one bucket for Terraform state in your cloud. Turn on versioning. Then add `backend.tf` to your cloud's folder (`clouds/<cloud>/`), with the block for your cloud:

```hcl
terraform {
  backend "gcs" {
    bucket = "BUCKET"
    prefix = "registry"
  }
}
```

```hcl
terraform {
  backend "s3" {
    bucket = "BUCKET"
    key    = "registry/terraform.tfstate"
    region = "REGION"
  }
}
```

```hcl
terraform {
  backend "azurerm" {
    resource_group_name  = "RESOURCE_GROUP"
    storage_account_name = "STORAGE_ACCOUNT"
    container_name       = "tfstate"
    key                  = "registry.tfstate"
  }
}
```

## Step 3. Set repository variables

In **Settings > Secrets and variables > Actions**, set these.

| Name | Kind | Value |
| --- | --- | --- |
| `CLOUD` | variable | `gcp`, `aws` or `azure` |
| `GCP_WORKLOAD_IDENTITY_PROVIDER` | variable | GCP only: full provider name |
| `GCP_SERVICE_ACCOUNT` | variable | GCP only: service account email |
| `AWS_ROLE_ARN` | variable | AWS only: role ARN |
| `AWS_REGION` | variable | AWS only: same region as `region` in tfvars |
| `AZURE_CLIENT_ID` | variable | Azure only |
| `AZURE_TENANT_ID` | variable | Azure only |
| `AZURE_SUBSCRIPTION_ID` | variable | Azure only |
| `AUTH_SERVICE_API_KEY` | secret | GCP only for now. FidesLayer supplies the value. |
| `ALLOW_DESTROY` | variable | Optional. Set to `true` only when a release must delete or replace resources. Without it, the main apply stops on any delete or replace. |

## Step 4. Edit the tfvars file

In your cloud's folder, rename `deploy.auto.tfvars.example` to `deploy.auto.tfvars`. Set `region`, `domain`, `registry_version`, `auth_service_url` and `cors_origin`. GCP only: also set `project`. This is the only file you edit. The API key comes from the secret in Step 3, not from this file. The folder must match the `CLOUD` repository variable.

## Step 5. Merge

Open a pull request with your changes. Review the plan comment on the pull request, then merge to `main`.

## AWS: one-time steps after the first apply

Run these once, after `terraform apply` on `main`. The module prints the names and ARNs you need as outputs. Full details are in `modules/aws/README.md`.

1. **Set the database URL.** ECS cannot build the URL from the RDS-managed secret, so write it yourself. Use `sslmode=require`:

   ```sh
   MASTER=$(aws secretsmanager get-secret-value --secret-id <database_master_user_secret_arn> --query SecretString --output text)
   PASS=$(printf '%s' "$MASTER" | jq -r .password | python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.stdin.read().strip(),safe=""))')
   aws secretsmanager put-secret-value --secret-id <database_url_secret_name> \
     --secret-string "postgresql://fideslayer_api:${PASS}@<database_endpoint>:5432/fideslayer_registry?sslmode=require"
   ```

   RDS rotates the master password about every 7 days by default. Run this step again after each rotation, or new database connections fail.

2. **Set the auth-service API key.** The task does not start until steps 1 and 2 are done:

   ```sh
   aws secretsmanager put-secret-value --secret-id <auth_api_key_secret_name> --secret-string '<AUTH_SERVICE_API_KEY>'
   ```

   After steps 1 and 2, and after each rotation, force a new deployment so running tasks read the secrets: `aws ecs update-service --cluster <ecs_cluster_name> --service <ecs_service_name> --force-new-deployment`.

3. **Validate the certificate.** Add the `acm_validation_records` output as DNS CNAME records. Wait until ACM shows the certificate as issued. If the apply failed on the HTTPS listener, apply again after validation.

4. **Point the domain at the load balancer.** Create a DNS ALIAS (or CNAME) for `domain` to `load_balancer_dns_name`.

The database connection uses `sslmode=require`. It encrypts traffic but does not verify the server certificate. This is a known gap in the AWS module.

## Updates

Renovate opens a pull request when FidesLayer publishes a new release. It changes the module `ref` in `clouds/<cloud>/main.tf` and `registry_version` in that folder's tfvars together. It never merges by itself. Read the release notes linked in the pull request, check the plan comment, then merge.

## Rollback

Revert the update pull request on `main`. The workflow applies the reverted state. Check the release notes first. Some releases change data, and those notes say whether a revert is safe.