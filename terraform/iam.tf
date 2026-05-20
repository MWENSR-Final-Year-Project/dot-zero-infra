# -------------------------
# Workload Identity
# -------------------------

# GCP Service Account for all dot-zero workloads
resource "google_service_account" "workload" {
  account_id   = "dot-zero-workload"
  display_name = "DotZero GKE Workload Identity SA"
}

# GCS: full access including bucket metadata (storage.buckets.get required by TF writers)
resource "google_storage_bucket_iam_member" "workload_gcs" {
  bucket = google_storage_bucket.training.name
  role   = "roles/storage.admin"
  member = "serviceAccount:${google_service_account.workload.email}"
}

# Bigtable: read + write
resource "google_bigtable_instance_iam_member" "workload_bigtable" {
  instance = google_bigtable_instance.metrics.name
  role     = "roles/bigtable.user"
  member   = "serviceAccount:${google_service_account.workload.email}"
}

# Workload Identity binding: k8s SA → GCP SA
# Depends on both node pools so the identity pool exists before we bind to it.
resource "google_service_account_iam_member" "workload_identity_binding" {
  service_account_id = google_service_account.workload.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${var.project_id}.svc.id.goog[dot-zero/dot-zero-workload-sa]"

  depends_on = [
    google_container_cluster.primary,
    google_container_node_pool.cpu,
  ]
}

# -------------------------
# Kubernetes Service Account (managed by Helm in namespace dot-zero)
# -------------------------
# The KSA is created by helm/dot-zero/templates/serviceaccount.yaml.
# After `terraform apply`, run:
#   helm upgrade --install dot-zero helm/dot-zero -f helm/dot-zero/values.yaml

output "workload_sa_email" {
  value = google_service_account.workload.email
}

output "gke_cluster_name" {
  value = google_container_cluster.primary.name
}

output "gcs_bucket" {
  value = google_storage_bucket.training.name
}

output "bigtable_instance" {
  value = google_bigtable_instance.metrics.name
}
