terraform {
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
  }
  required_version = ">= 1.5"
}

provider "google" {
  project = var.project_id
  region  = var.region
}

# -------------------------
# GCS Bucket
# -------------------------
resource "google_storage_bucket" "training" {
  name          = var.gcs_bucket_name
  location      = var.region
  force_destroy = true

  uniform_bucket_level_access = true

  lifecycle_rule {
    condition {
      age            = 90
      matches_prefix = ["checkpoints/"]
    }
    action {
      type = "Delete"
    }
  }
}

# -------------------------
# Bigtable
# -------------------------
resource "google_bigtable_instance" "metrics" {
  name         = var.bigtable_instance_id
  display_name = "DotZero Metrics"
  deletion_protection = false

  cluster {
    cluster_id   = "${var.bigtable_instance_id}-c1"
    zone         = var.zone
    num_nodes    = 1
    storage_type = "SSD"
  }
}

resource "google_bigtable_table" "metrics" {
  name          = "metrics"
  instance_name = google_bigtable_instance.metrics.name

  column_family {
    family = "metrics"
  }
}

resource "google_bigtable_table" "eval_metrics" {
  name          = "eval_metrics"
  instance_name = google_bigtable_instance.metrics.name

  column_family {
    family = "eval_metrics"
  }
}

resource "google_bigtable_table" "game_queue" {
  name          = "game_queue"
  instance_name = google_bigtable_instance.metrics.name

  column_family {
    family = "game"
  }
}

resource "google_bigtable_gc_policy" "game_queue_ttl" {
  table         = google_bigtable_table.game_queue.name
  instance_name = google_bigtable_instance.metrics.name
  column_family = "game"

  max_age {
    duration = "72h"
  }
}

# -------------------------
# Artifact Registry
# -------------------------
resource "google_artifact_registry_repository" "images" {
  location      = var.region
  repository_id = "dot-zero"
  format        = "DOCKER"
}
