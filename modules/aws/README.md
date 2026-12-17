# AWS module

Runs the FidesLayer registry on AWS. Called from a Terraform root with `source = "git::https://github.com/fideslayer/registry-deploy.git//modules/aws?ref=v0.1.0"`.

## Versions

Two forms of one release. Renovate updates both together.

| Where | Form | Example |
| --- | --- | --- |
| Module source `ref` | git tag, with `v` | `v0.1.0` |
| `registry_version` input | SemVer, no `v` | `0.1.0` |

`registry_version` is the Docker image tag: the module runs `ghcr.io/fideslayer/registry:<registry_version>`. The `v` form is used only for git refs. The `modules/gcp` input uses the same form. The `modules/azure` input builds the image tag as `v<registry_version>`, which does not match this convention. Align it before any Azure release.

## What it creates

- **Network.** A new VPC with two public subnets (load balancer), two private subnets (tasks, database, EFS) and one NAT gateway. Or your existing VPC (`vpc_id`).
- **Registry service.** ECS Fargate, one task, in private subnets. Image `ghcr.io/fideslayer/registry:<registry_version>`. Health check `GET /health` on port 8787.
- **Load balancer.** Application Load Balancer. HTTPS on 443 with an ACM certificate for `domain`. HTTP on 80 redirects to HTTPS. Access logs to an S3 bucket this module creates.
- **Database.** RDS PostgreSQL 17 in private subnets. `rds.force_ssl = 1`. Encrypted storage, 7-day backups, deletion protection. The master password is managed by RDS in Secrets Manager.
- **Artifacts.** EFS file system mounted at `/artifacts`. Artifacts survive task restarts.
- **Secrets.** Secrets Manager entries for `API_DATABASE_URL` and `AUTH_SERVICE_API_KEY`. Each value is set by the operator, never by Terraform.
- **Logs.** CloudWatch log group, 30-day retention.

## Why ECS Fargate, not App Runner

App Runner cannot mount EFS, so artifacts would not survive a restart. ECS also injects secrets from Secrets Manager and runs a deployment circuit breaker.

## Network modes

- **Private (default, `public_tasks = false`).** Tasks run in private subnets with no public IP. They reach GHCR and the auth-service through the NAT gateway. The load balancer is the only path in.
- **Public (`public_tasks = true`).** Tasks run in public subnets with public IPs. No NAT gateway is needed, so this is cheaper. Tasks are reachable from the internet on the security-group rules, which allow only the load balancer. Choose this only when your isolation rules allow it.

With `vpc_id`, the private subnets must have a route to a NAT gateway (or to a proxy that reaches GHCR and the auth-service). The module does not create routes in an existing VPC.

## Inputs

| Name | Required | Default | Meaning |
| --- | --- | --- | --- |
| `region` | yes | | AWS region. Must match the provider region of the calling root. |
| `domain` | yes | | Public hostname, for example `registry.example.com`. |
| `registry_version` | yes | | SemVer without `v`. Sets the image tag. |
| `auth_service_url` | yes | | Auth-service base URL. Sets `AUTH_SERVICE_URL` and `REGISTRY_TOKEN_ISSUER`. |
| `cors_origin` | yes | | Web app origin. Sets `API_CORS_ALLOWED_ORIGINS`. |
| `scoped_token_jwks_url` | no | `""` | Sets `REGISTRY_SCOPED_TOKEN_JWKS_URL`. |
| `name` | no | `fideslayer-registry` | Prefix for all resource names. |
| `vpc_id` | no | `null` | Existing VPC. When set, also pass `public_subnet_ids` and `private_subnet_ids`. |
| `vpc_cidr` | no | `10.42.0.0/16` | CIDR for a VPC this module creates. |
| `public_subnet_ids` | no | `null` | Two public subnets in different AZs, for the load balancer. |
| `private_subnet_ids` | no | `null` | Two private subnets in different AZs, with NAT egress. |
| `public_tasks` | no | `false` | Run tasks in public subnets with public IPs. See Network modes. |
| `alb_access_logs_enabled` | no | `true` | Write ALB access logs to a bucket this module creates. |
| `acm_certificate_arn` | no | `null` | Existing ACM certificate for `domain` in this region. Null creates one. |
| `db_instance_class` | no | `db.t4g.micro` | RDS instance class. |
| `task_cpu` | no | `512` | Fargate CPU units. |
| `task_memory` | no | `1024` | Fargate memory in MiB. |

## Outputs

| Name | Meaning |
| --- | --- |
| `registry_url` | Public HTTPS URL. Equals `API_BASE_URL`. |
| `load_balancer_dns_name` | Target of the DNS ALIAS or CNAME for `domain`. |
| `acm_validation_records` | DNS records that validate the new certificate. |
| `auth_api_key_secret_name` | Secret that holds `AUTH_SERVICE_API_KEY`. |
| `database_url_secret_name` | Secret that holds `API_DATABASE_URL`. |
| `database_master_user_secret_arn` | RDS-managed secret with the master username and password. |
| `database_endpoint` | RDS address. Reachable from registry tasks only. |
| `alb_access_logs_bucket` | Bucket that receives ALB access logs. Empty when logs are off. |
| `ecs_cluster_name`, `ecs_service_name` | Service identifiers for status checks. |

## After the first apply

1. **Set the database URL.** The registry reads only `API_DATABASE_URL`. ECS cannot build that string from the RDS-managed secret, so you write it once. Use `sslmode=require`:

   ```sh
   MASTER=$(aws secretsmanager get-secret-value --secret-id <database_master_user_secret_arn> --query SecretString --output text)
   PASS=$(printf '%s' "$MASTER" | jq -r .password | python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.stdin.read().strip(),safe=""))')
   aws secretsmanager put-secret-value --secret-id <database_url_secret_name> \
     --secret-string "postgresql://fideslayer_api:${PASS}@<database_endpoint>:5432/fideslayer_registry?sslmode=require"
   ```

   RDS rotates the master password about every 7 days by default. The URL secret does not follow rotation, so run this step again after each rotation. Until a least-privilege app user replaces the master user here, tasks lose database access after the first rotation.

2. **Set the auth-service API key.**

   ```sh
   aws secretsmanager put-secret-value \
     --secret-id <auth_api_key_secret_name> \
     --secret-string '<AUTH_SERVICE_API_KEY>'
   ```

   The task does not start until steps 1 and 2 are done. ECS reads secrets only at task start, so after steps 1 and 2 and after each rotation, force a new deployment:
   ```sh
   aws ecs update-service --cluster <ecs_cluster_name> --service <ecs_service_name> --force-new-deployment
   ```

3. **Validate the certificate.** Unless you passed `acm_certificate_arn`, add the `acm_validation_records` as DNS CNAME records. The HTTPS listener needs an issued certificate. If the apply fails on the listener, validate the record and apply again.

4. **Point the domain at the load balancer.** Create a DNS ALIAS or CNAME for `domain` to `load_balancer_dns_name`.

## Deploy role permissions (default scope)

The role that GitHub OIDC assumes needs these actions. Scope each resource to the name prefix (`fideslayer-registry*`) where the service supports it. Do not grant administrator access.

| Service | Purpose |
| --- | --- |
| `ec2` | VPC, subnets, route tables, NAT, security groups, EIP |
| `elasticloadbalancing` | ALB, listeners, target group |
| `ecs` | Cluster, task definition, service |
| `rds` | Instance, subnet group, parameter group |
| `elasticfilesystem` | File system, mount targets |
| `secretsmanager` | Secrets and versions. Read the RDS-managed secret |
| `s3` | Access-log bucket, its policy and lifecycle |
| `logs` | Log group |
| `acm` | Certificate and validation |
| `iam` | Create and attach the execution role and its policies. `iam:PassRole` for the execution role only |

## Compliance notes and gaps

- **Database TLS verifies the server only partly.** `sslmode=require` encrypts the connection but does not verify the server certificate. `sslmode=verify-full` with the RDS CA bundle is the stronger setting. The registry image does not document loading a custom CA file, so this module keeps `require`. Confirm the image can load the RDS CA bundle before you change it. Until then, record this as a known gap for auditors.
- **Image access.** The module pulls `ghcr.io/fideslayer/registry` without credentials. The image must be public on GHCR.
- **Artifacts.** The `/artifacts` EFS mount has no access point. The image must allow writes to it as its runtime user.
- **Single task and single database.** No Multi-AZ, no autoscaling.
- **One NAT gateway.** It is a single point of failure in one AZ.
- **Deletion protection.** `terraform destroy` fails while it is on, for the database and the load balancer. Turn it off first and take a final snapshot.
- **Terraform state.** It does not hold the database password. It still holds the secret ARNs and the registry configuration. Keep the state bucket private.
- **Log retention.** ALB access logs expire after 365 days. Change the lifecycle rule in `load_balancer.tf` to match your policy.
