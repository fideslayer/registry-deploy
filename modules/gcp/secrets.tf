resource "google_secret_manager_secret" "database_url" {
  secret_id = "registry-api-database-url"

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis]
}

# shortcut: sslmode=disable matches the Compose setup. Traffic stays on the private VPC.
# Upgrade: require TLS once the registry supports a CA bundle for Cloud SQL.
resource "google_secret_manager_secret_version" "database_url" {
  secret      = google_secret_manager_secret.database_url.id
  secret_data = "postgresql://${google_sql_user.registry.name}:${random_password.database.result}@${google_sql_database_instance.registry.private_ip_address}:5432/${google_sql_database.registry.name}?sslmode=disable"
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

resource "google_secret_manager_secret" "registry_pull_token" {
  count = var.registry_pull_token == null ? 0 : 1

  secret_id = "registry-ghcr-pull-token"

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "registry_pull_token" {
  count = var.registry_pull_token == null ? 0 : 1

  secret      = google_secret_manager_secret.registry_pull_token[0].id
  secret_data = var.registry_pull_token
}

# Artifact Registry reads the token from Secret Manager when it pulls from ghcr.io.
resource "google_secret_manager_secret_iam_member" "pull_token_accessor" {
  count = var.registry_pull_token == null ? 0 : 1

  secret_id = google_secret_manager_secret.registry_pull_token[0].id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_project_service_identity.artifactregistry[0].email}"
}

# Creates the Artifact Registry service agent. Enabling the API alone does not always create it.
resource "google_project_service_identity" "artifactregistry" {
  count = var.registry_pull_token == null ? 0 : 1

  provider = google-beta
  service  = "artifactregistry.googleapis.com"
}
