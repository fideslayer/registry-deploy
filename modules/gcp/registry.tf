# Cloud Run cannot pull from ghcr.io directly. Artifact Registry proxies it.
# ghcr.io/fideslayer/registry is public, so the proxy needs no credentials.
resource "google_artifact_registry_repository" "ghcr_proxy" {
  location      = var.region
  repository_id = "ghcr-fideslayer"
  format        = "DOCKER"
  mode          = "REMOTE_REPOSITORY"

  remote_repository_config {
    description = "Pull-through cache of ghcr.io"

    docker_repository {
      custom_repository {
        uri = "https://ghcr.io"
      }
    }
  }

  depends_on = [google_project_service.apis]
}

resource "google_artifact_registry_repository_iam_member" "runtime_reader" {
  location   = var.region
  repository = google_artifact_registry_repository.ghcr_proxy.name
  role       = "roles/artifactregistry.reader"
  member     = "serviceAccount:${google_service_account.registry.email}"
}

resource "google_cloud_run_v2_service" "registry" {
  name     = "registry"
  location = var.region
  ingress  = "INGRESS_TRAFFIC_ALL"

  template {
    service_account = google_service_account.registry.email

    scaling {
      min_instance_count = var.min_instances
      max_instance_count = var.max_instances
    }

    vpc_access {
      egress = "PRIVATE_RANGES_ONLY"

      network_interfaces {
        network    = google_compute_network.registry.name
        subnetwork = google_compute_subnetwork.registry.name
      }
    }

    containers {
      image = "${var.region}-docker.pkg.dev/${google_artifact_registry_repository.ghcr_proxy.project}/${google_artifact_registry_repository.ghcr_proxy.repository_id}/fideslayer/registry:${var.registry_version}"

      ports {
        container_port = 8787
      }

      env {
        name  = "API_BIND_ADDR"
        value = "0.0.0.0:8787"
      }
      env {
        name  = "API_BASE_URL"
        value = "https://${var.domain}"
      }
      env {
        name = "API_DATABASE_URL"
        value_source {
          secret_key_ref {
            secret = google_secret_manager_secret.database_url.secret_id
            # Pinned, so that a new URL rolls a new revision.
            version = google_secret_manager_secret_version.database_url.version
          }
        }
      }
      env {
        name  = "AUTH_SERVICE_URL"
        value = var.auth_service_url
      }
      env {
        name = "AUTH_SERVICE_API_KEY"
        value_source {
          secret_key_ref {
            secret  = google_secret_manager_secret.auth_service_api_key.secret_id
            version = "latest"
          }
        }
      }
      env {
        name  = "API_CORS_ALLOWED_ORIGINS"
        value = var.cors_origin
      }
      env {
        name  = "REGISTRY_TOKEN_ISSUER"
        value = var.auth_service_url
      }
      dynamic "env" {
        for_each = var.scoped_token_jwks_url == "" ? [] : [1]

        content {
          name  = "REGISTRY_SCOPED_TOKEN_JWKS_URL"
          value = var.scoped_token_jwks_url
        }
      }
      env {
        name  = "RUST_LOG"
        value = "info"
      }

      startup_probe {
        http_get {
          path = "/health"
          port = 8787
        }
      }

      liveness_probe {
        http_get {
          path = "/health"
          port = 8787
        }
      }
    }
  }

  lifecycle {
    precondition {
      condition     = var.auth_service_api_key != null
      error_message = "auth_service_api_key is required. Pass it to the module."
    }
  }

  depends_on = [
    google_project_service.apis,
    google_secret_manager_secret_iam_member.database_url_accessor,
    google_secret_manager_secret_iam_member.auth_service_api_key_accessor,
    google_artifact_registry_repository_iam_member.runtime_reader,
    google_secret_manager_secret_version.database_url,
    google_secret_manager_secret_version.auth_service_api_key,
    terraform_data.db_bootstrap,
  ]
}

# The registry authenticates callers itself with tokens. The endpoint must be reachable from browsers.
resource "google_cloud_run_v2_service_iam_member" "public_invoker" {
  name     = google_cloud_run_v2_service.registry.name
  location = var.region
  role     = "roles/run.invoker"
  member   = "allUsers"
}

# Cloud Run domain mapping issues a Google-managed TLS certificate. Needs a DNS record (see outputs).
resource "google_cloud_run_domain_mapping" "registry" {
  location = var.region
  name     = var.domain

  metadata {
    namespace = google_cloud_run_v2_service.registry.project
  }

  spec {
    route_name = google_cloud_run_v2_service.registry.name
  }
}
output "registry_url" {
  description = "Public https URL of the registry. Same value as API_BASE_URL and the workspace registry URL."
  value       = "https://${var.domain}"
}

output "cloud_run_url" {
  description = "Default Cloud Run URL. Works before the DNS record points at the domain."
  value       = google_cloud_run_v2_service.registry.uri
}

output "dns_records" {
  description = "DNS records to create for var.domain. Empty until the domain mapping reports its records."
  value       = try(google_cloud_run_domain_mapping.registry.status[0].resource_records, [])
}
