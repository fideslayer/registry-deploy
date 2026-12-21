# Database bootstrap. Runs inside the VPC because the instance has no public IP.
# The bootstrap job uses the admin login once. It hands the registry database to the runtime login,
# which runs the registry migrations at start. The registry never receives the admin password.

resource "google_secret_manager_secret" "database_admin_password" {
  secret_id = "registry-db-admin-password"

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "database_admin_password" {
  secret      = google_secret_manager_secret.database_admin_password.id
  secret_data = random_password.database.result
}

resource "google_service_account" "db_bootstrap" {
  account_id   = "registry-db-bootstrap"
  display_name = "Registry database bootstrap job"
}

# Only the bootstrap identity reads the admin password. The runtime identity does not.
resource "google_secret_manager_secret_iam_member" "admin_password_accessor" {
  secret_id = google_secret_manager_secret.database_admin_password.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.db_bootstrap.email}"
}

# Pull-through cache of Docker Hub, so the job can use the official postgres image.
resource "google_artifact_registry_repository" "docker_hub_proxy" {
  location      = var.region
  repository_id = "docker-hub"
  format        = "DOCKER"
  mode          = "REMOTE_REPOSITORY"

  remote_repository_config {
    description = "Pull-through cache of Docker Hub"

    docker_repository {
      public_repository = "DOCKER_HUB"
    }
  }

  depends_on = [google_project_service.apis]
}

resource "google_artifact_registry_repository_iam_member" "db_bootstrap_reader" {
  location   = var.region
  repository = google_artifact_registry_repository.docker_hub_proxy.name
  role       = "roles/artifactregistry.reader"
  member     = "serviceAccount:${google_service_account.db_bootstrap.email}"
}

resource "google_cloud_run_v2_job" "db_bootstrap" {
  name     = "registry-db-bootstrap"
  location = var.region

  template {
    template {
      service_account = google_service_account.db_bootstrap.email
      max_retries     = 0
      timeout         = "300s"

      vpc_access {
        egress = "PRIVATE_RANGES_ONLY"

        network_interfaces {
          network    = google_compute_network.registry.name
          subnetwork = google_compute_subnetwork.registry.name
        }
      }

      containers {
        image   = "${var.region}-docker.pkg.dev/${google_artifact_registry_repository.docker_hub_proxy.project}/${google_artifact_registry_repository.docker_hub_proxy.repository_id}/library/postgres:17-alpine"
        command = ["psql"]
        args = [
          "-v", "ON_ERROR_STOP=1",
          "-c", "ALTER DATABASE ${google_sql_database.registry.name} OWNER TO ${google_sql_user.runtime.name}",
        ]

        env {
          name  = "PGHOST"
          value = google_sql_database_instance.registry.private_ip_address
        }
        env {
          name  = "PGUSER"
          value = google_sql_user.registry.name
        }
        env {
          name  = "PGDATABASE"
          value = "postgres"
        }
        env {
          name  = "PGSSLMODE"
          value = "require"
        }
        env {
          name = "PGPASSWORD"
          value_source {
            secret_key_ref {
              secret  = google_secret_manager_secret.database_admin_password.secret_id
              version = "latest"
            }
          }
        }
      }
    }
  }

  depends_on = [
    google_project_service.apis,
    google_secret_manager_secret_iam_member.admin_password_accessor,
    google_secret_manager_secret_version.database_admin_password,
    google_artifact_registry_repository_iam_member.db_bootstrap_reader,
  ]
}

# shortcut: the provider cannot start a Cloud Run job, so gcloud runs it. Replace with a native resource when the provider can start jobs.
resource "terraform_data" "db_bootstrap" {
  triggers_replace = google_cloud_run_v2_job.db_bootstrap.template[0].template[0].containers[0].args

  provisioner "local-exec" {
    command = "gcloud run jobs execute ${google_cloud_run_v2_job.db_bootstrap.name} --project=${google_cloud_run_v2_job.db_bootstrap.project} --region=${var.region} --wait"
  }
}
