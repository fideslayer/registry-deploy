# Setup

Five steps. Your cloud account runs the registry. FidesLayer maintains the modules. You approve update pull requests.

## What gets created

One registry deployment in your cloud account: a container service, a managed database, object storage for state and logs, a public endpoint on your domain, and the identity and network rules they need. The exact resource list comes with the first module release (`modules/<cloud>/`).

Rough cost (estimate, not measured): low tens of US dollars per month for a small setup, before traffic. Measured figures come with the first module release.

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
| `REGISTRY_PULL_TOKEN` | secret | Only while the registry image is private. See the TODO below. |
| `ALLOW_DESTROY` | variable | Optional. Set to `true` only when a release must delete or replace resources. Without it, the main apply stops on any delete or replace. |

## Step 4. Edit the tfvars file

In your cloud's folder, rename `deploy.auto.tfvars.example` to `deploy.auto.tfvars`. Set `region`, `domain`, `registry_version`, `auth_service_url` and `cors_origin`. This is the only file you edit. The folder must match the `CLOUD` repository variable.

## Step 5. Merge

Open a pull request with your changes. The `deploy` workflow runs `tofu init` and `tofu plan`, and comments the plan on the pull request. The `ci` workflow checks formatting and validity. Review the plan, then merge to `main`. On `main`, the workflow plans again, stops if the plan deletes or replaces anything (unless `ALLOW_DESTROY=true`), and then applies that saved plan.

The workflows use only these actions: `actions/checkout`, `actions/github-script`, `opentofu/setup-opentofu` and `google-github-actions/auth`. Each is pinned to a full commit SHA. The AWS and Azure logins call the AWS and Azure CLIs directly.

## Updates

Renovate opens a pull request when FidesLayer publishes a new release. It changes the module `ref` in `clouds/<cloud>/main.tf` and `registry_version` in that folder's tfvars together. It never merges by itself. Read the release notes linked in the pull request, check the plan comment, then merge.

## Rollback

Revert the update pull request on `main`. The workflow applies the reverted state. Check the release notes first. Some releases change data, and those notes say whether a revert is safe.

## TODO (owner): registry image visibility

TODO(owner): `ghcr.io/fideslayer/registry` is private on GHCR today, so customers cannot pull it. Either make the package public, or keep the `REGISTRY_PULL_TOKEN` secret path for each customer. This repository does not change GHCR visibility.
