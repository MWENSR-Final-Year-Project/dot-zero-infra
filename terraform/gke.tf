# -------------------------
# GKE Cluster
# -------------------------
resource "google_container_cluster" "primary" {
  name     = var.gke_cluster_name
  location = var.zone

  # Remove default node pool — we create our own below
  remove_default_node_pool = true
  initial_node_count       = 1
  deletion_protection      = false

  workload_identity_config {
    workload_pool = "${var.project_id}.svc.id.goog"
  }
}

# CPU node pool — selfplay + eval workers
resource "google_container_node_pool" "cpu" {
  name       = "cpu-pool"
  cluster    = google_container_cluster.primary.name
  location   = var.zone
  node_count = var.cpu_node_count

  autoscaling {
    min_node_count = 1
    max_node_count = 16
  }

  node_config {
    machine_type = "n2-standard-4"
    disk_size_gb = 50
    spot         = var.spot

    oauth_scopes = [
      "https://www.googleapis.com/auth/cloud-platform",
    ]

    workload_metadata_config {
      mode = "GKE_METADATA"
    }
  }
}

# GPU node pool removed — T4 unavailable in this region.
# Trainer runs on CPU pool (viable for 4x4 board with small network).
