# Database bootstrap. Runs inside the VPC because the instance has no public IP.
# The bootstrap job uses the admin login to run bootstrap/bootstrap.sh and bootstrap/bootstrap.sql. They create the runtime login
# and hand it the registry database. The runtime login runs the registry migrations at start.
# The registry never receives the admin password.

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

resource "google_secret_manager_secret" "database_runtime_password" {
  secret_id = "registry-db-runtime-password"

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "database_runtime_password" {
  secret      = google_secret_manager_secret.database_runtime_password.id
  secret_data = random_password.runtime.result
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

resource "google_secret_manager_secret_iam_member" "runtime_password_accessor" {
  secret_id = google_secret_manager_secret.database_runtime_password.id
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
        command = ["sh", "-c"]
        args    = [file("${path.module}/bootstrap/bootstrap.sh")]

        env {
          name  = "RUNTIME_ROLE"
          value = local.runtime_role
        }
        env {
          name  = "BOOTSTRAP_SQL"
          value = file("${path.module}/bootstrap/bootstrap.sql")
        }
        env {
          name = "RUNTIME_PASSWORD"
          value_source {
            secret_key_ref {
              secret  = google_secret_manager_secret.database_runtime_password.secret_id
              version = "latest"
            }
          }
        }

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
          value = google_sql_database.registry.name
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
    google_secret_manager_secret_iam_member.runtime_password_accessor,
    google_secret_manager_secret_version.database_runtime_password,
    google_artifact_registry_repository_iam_member.db_bootstrap_reader,
  ]
}

# shortcut: google 6.x cannot run a Cloud Run job, so gcloud runs it. google 7.x has run_execution_token on the job: use it when the module moves to 7.x.
# google-beta 6.x has it too. Not used: every calling root would have to configure that provider, and it is not
# checked that a failed execution runs again on the next apply, as a failed provisioner does.
resource "terraform_data" "db_bootstrap" {
  # A new script or runtime password runs the job again. So does a recreated or changed instance, database or admin.
  triggers_replace = [
    google_cloud_run_v2_job.db_bootstrap.template[0].template[0].containers[0].args,
    filesha256("${path.module}/bootstrap/bootstrap.sql"),
    google_secret_manager_secret_version.database_runtime_password.id,
  ]

  lifecycle {
    replace_triggered_by = [
      # The ids, so that an in-place update, such as a new tier, does not count as a replacement.
      google_sql_database_instance.registry.id,
      google_sql_database.registry.id,
      google_sql_user.registry.id,
    ]
  }

  provisioner "local-exec" {
    command = "gcloud run jobs execute ${google_cloud_run_v2_job.db_bootstrap.name} --project=${google_cloud_run_v2_job.db_bootstrap.project} --region=${var.region} --wait"
  }
}
