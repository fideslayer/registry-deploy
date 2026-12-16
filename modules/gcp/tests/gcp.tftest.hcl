mock_provider "google" {
  mock_data "google_project" {
    defaults = {
      id         = "projects/test-project"
      project_id = "test-project"
      number     = "123456789"
    }
  }
}

mock_provider "google-beta" {}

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

run "plan_without_api_key_fails" {
  command = plan

  variables {
    auth_service_api_key = null
  }

  expect_failures = [
    google_cloud_run_v2_service.registry,
  ]
}

run "plan_pull_token_needs_username" {
  command = plan

  variables {
    registry_pull_token    = "test-pull-token"
    registry_pull_username = null
  }

  expect_failures = [
    google_artifact_registry_repository.ghcr_proxy,
  ]
}

run "rejects_bad_version" {
  command = plan

  variables {
    registry_version = "v0.1.0"
  }

  expect_failures = [
    var.registry_version,
  ]
}
