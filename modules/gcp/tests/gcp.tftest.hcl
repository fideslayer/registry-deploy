mock_provider "google" {}

mock_provider "random" {}

variables {
  region               = "europe-west1"
  domain               = "registry.example.com"
  registry_version     = "0.1.0"
  auth_service_url     = "https://auth.example.com"
  auth_service_api_key = "test-api-key"
  cors_origin          = "https://app.example.com"
}

run "plan_defaults_are_protected" {
  command = plan

  # Cloud SQL validates the network ID format, so the mock needs a real-looking value.
  override_resource {
    target = google_compute_network.registry
    values = {
      id = "projects/test-project/global/networks/registry"
    }
  }

  assert {
    condition     = google_sql_database_instance.registry.deletion_protection == true
    error_message = "Cloud SQL instance must have deletion protection on."
  }

  assert {
    condition     = google_sql_database_instance.registry.settings[0].ip_configuration[0].ipv4_enabled == false
    error_message = "Cloud SQL instance must not have a public IP."
  }

  assert {
    condition     = google_cloud_run_v2_service.registry.template[0].scaling[0].min_instance_count == 1
    error_message = "min_instances default must be 1."
  }
}

run "database_url_uses_runtime_role" {
  # Plan only: the bootstrap trigger runs gcloud when applied. Plan needs known values for the URL.
  command = plan

  override_resource {
    target = google_compute_network.registry
    values = {
      id = "projects/test-project/global/networks/registry"
    }
  }

  override_resource {
    target = google_sql_database_instance.registry
    values = {
      private_ip_address = "10.21.0.3"
    }
  }

  override_resource {
    target = random_password.runtime
    values = {
      result = "runtime-pw"
    }
  }

  override_resource {
    target = google_secret_manager_secret_version.database_url
    values = {
      version = "7"
    }
  }

  assert {
    condition     = one([for e in google_cloud_run_v2_service.registry.template[0].containers[0].env : e.value_source[0].secret_key_ref[0].version if e.name == "API_DATABASE_URL"]) == "7"
    error_message = "The service must pin the database URL version, so that a new URL rolls a new revision."
  }

  assert {
    condition     = google_secret_manager_secret_version.database_url.secret_data == "postgresql://fideslayer_runtime:runtime-pw@10.21.0.3:5432/fideslayer_registry?sslmode=require"
    error_message = "API_DATABASE_URL must use the runtime role, not the admin login."
  }

  assert {
    condition     = one([for e in google_cloud_run_v2_job.db_bootstrap.template[0].template[0].containers[0].env : e.value if e.name == "RUNTIME_ROLE"]) == "fideslayer_runtime"
    error_message = "Bootstrap must set up the runtime role of the database URL."
  }
}

run "database_url_never_disables_tls" {
  command = plan

  # Cloud SQL validates the network ID format, so the mock needs a real-looking value.
  override_resource {
    target = google_compute_network.registry
    values = {
      id = "projects/test-project/global/networks/registry"
    }
  }

  override_resource {
    target = google_sql_database_instance.registry
    values = {
      private_ip_address = "10.21.0.3"
    }
  }

  override_resource {
    target = random_password.runtime
    values = {
      result = "runtime-pw"
    }
  }

  assert {
    condition     = !strcontains(google_secret_manager_secret_version.database_url.secret_data, "sslmode=disable")
    error_message = "API_DATABASE_URL must never contain sslmode=disable."
  }

  assert {
    condition     = google_sql_database_instance.registry.settings[0].ip_configuration[0].ssl_mode == "ENCRYPTED_ONLY"
    error_message = "Cloud SQL must refuse plaintext connections."
  }
}

run "plan_without_api_key_fails" {
  command = plan

  override_resource {
    target = google_compute_network.registry
    values = {
      id = "projects/test-project/global/networks/registry"
    }
  }

  variables {
    auth_service_api_key = null
  }

  expect_failures = [
    google_cloud_run_v2_service.registry,
  ]
}

run "rejects_bad_version" {
  command = plan

  override_resource {
    target = google_compute_network.registry
    values = {
      id = "projects/test-project/global/networks/registry"
    }
  }

  variables {
    registry_version = "v0.1.0"
  }

  expect_failures = [
    var.registry_version,
  ]
}
