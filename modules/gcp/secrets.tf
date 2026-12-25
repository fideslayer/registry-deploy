resource "google_secret_manager_secret" "database_url" {
  secret_id = "registry-api-database-url"

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "database_url" {
  secret      = google_secret_manager_secret.database_url.id
  secret_data = "postgresql://${local.runtime_role}:${random_password.runtime.result}@${google_sql_database_instance.registry.private_ip_address}:5432/${google_sql_database.registry.name}?sslmode=require"

  # The URL names the runtime role, so it changes only after the bootstrap job has created that role.
  depends_on = [terraform_data.db_bootstrap]

  # Keep the old version until the new one exists. A failed bootstrap then leaves the running URL in place.
  lifecycle {
    create_before_destroy = true
  }
}

resource "google_secret_manager_secret_iam_member" "database_url_accessor" {
  secret_id = google_secret_manager_secret.database_url.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.registry.email}"
}

resource "google_secret_manager_secret" "auth_service_api_key" {
  secret_id = "registry-auth-service-api-key"

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "auth_service_api_key" {
  count = var.auth_service_api_key == null ? 0 : 1

  secret      = google_secret_manager_secret.auth_service_api_key.id
  secret_data = var.auth_service_api_key
}

resource "google_secret_manager_secret_iam_member" "auth_service_api_key_accessor" {
  secret_id = google_secret_manager_secret.auth_service_api_key.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.registry.email}"
}

