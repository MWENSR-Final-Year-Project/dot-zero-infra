variable "project_id" {
  description = "GCP project ID"
  type        = string
}

variable "region" {
  description = "GCP region"
  type        = string
  default     = "us-central1"
}

variable "zone" {
  description = "GCP zone for GKE cluster"
  type        = string
  default     = "us-central1-a"
}

variable "gcs_bucket_name" {
  description = "GCS bucket name for training data"
  type        = string
  default     = "dot-zero-training"
}

variable "bigtable_instance_id" {
  description = "Bigtable instance ID"
  type        = string
  default     = "dot-zero-metrics"
}

variable "gke_cluster_name" {
  description = "GKE cluster name"
  type        = string
  default     = "dot-zero-cluster"
}

variable "cpu_node_count" {
  description = "Number of CPU nodes for selfplay/eval pools"
  type        = number
  default     = 6
}

variable "gpu_node_count" {
  description = "Number of GPU nodes for training"
  type        = number
  default     = 1
}

variable "gpu_type" {
  description = "GPU accelerator type"
  type        = string
  default     = "nvidia-tesla-t4"
}

variable "spot" {
  description = "Use spot (preemptible) instances — ~70% cheaper, suitable for this workload"
  type        = bool
  default     = true
}
