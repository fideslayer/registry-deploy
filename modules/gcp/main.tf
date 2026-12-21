resource "google_project_service" "apis" {
  for_each = toset([
    "run.googleapis.com",
    "sqladmin.googleapis.com",
    "secretmanager.googleapis.com",
    "artifactregistry.googleapis.com",
    "servicenetworking.googleapis.com",
    "compute.googleapis.com",
  ])

  service            = each.value
  disable_on_destroy = false
}

# Private network for Cloud Run (direct VPC egress) and Cloud SQL (private IP).
resource "google_compute_network" "registry" {
  name                    = "registry"
  auto_create_subnetworks = false

  depends_on = [google_project_service.apis]
}

resource "google_compute_subnetwork" "registry" {
  name                     = "registry"
  region                   = var.region
  network                  = google_compute_network.registry.id
  ip_cidr_range            = "10.20.0.0/24"
  private_ip_google_access = true
}

resource "google_compute_global_address" "private_services" {
  name          = "registry-private-services"
  purpose       = "VPC_PEERING"
  address_type  = "INTERNAL"
  address       = "10.21.0.0"
  prefix_length = 16
  network       = google_compute_network.registry.id
}

resource "google_service_networking_connection" "private_services" {
  network                 = google_compute_network.registry.id
  service                 = "servicenetworking.googleapis.com"
  reserved_peering_ranges = [google_compute_global_address.private_services.name]
}

resource "random_password" "database" {
  length  = 32
  special = false
}

resource "random_password" "runtime" {
  length  = 32
  special = false
}

resource "google_sql_database_instance" "registry" {
  name                = "registry-postgres"
  region              = var.region
  database_version    = "POSTGRES_17"
  deletion_protection = true

  settings {
    tier = var.database_tier
    # Pin the edition. PostgreSQL 15+ defaults to ENTERPRISE_PLUS, which rejects the default tier.
    edition                     = "ENTERPRISE"
    deletion_protection_enabled = true
    disk_autoresize             = true

    backup_configuration {
      enabled                        = true
      point_in_time_recovery_enabled = true
    }

    ip_configuration {
      ipv4_enabled    = false
      private_network = google_compute_network.registry.id
      # Plaintext connections are refused. Clients connect with TLS (sslmode=require).
      ssl_mode = "ENCRYPTED_ONLY"
    }
  }

  depends_on = [google_service_networking_connection.private_services]
}

resource "google_sql_database" "registry" {
  name     = "fideslayer_registry"
  instance = google_sql_database_instance.registry.name
}

# Admin login. Used only by the bootstrap job, never by the registry.
resource "google_sql_user" "registry" {
  name     = "fideslayer_api"
  instance = google_sql_database_instance.registry.name
  password = random_password.database.result
}

# Runtime login the registry connects as. The bootstrap job makes it the owner of the registry database.
resource "google_sql_user" "runtime" {
  name     = "fideslayer_runtime"
  instance = google_sql_database_instance.registry.name
  password = random_password.runtime.result
}

resource "google_service_account" "registry" {
  account_id   = "registry-runtime"
  display_name = "Registry Cloud Run runtime"
}
