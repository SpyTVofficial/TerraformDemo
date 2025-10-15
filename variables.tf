variable "hcloud_token" {
  type        = string
  description = "Hetzner Cloud API token"
  sensitive   = true
}

variable "cluster_name" {
  description = "Name of the Kubernetes cluster"
  type        = string
  default     = "demo-cluster"
}

variable "public_key_path" {
  description = "Path to the public SSH key to upload to Hetzner Cloud"
  type        = string
  default     = ""
}

variable "run_ansible" {
  description = "Whether to run Ansible automatically after Terraform apply"
  type        = bool
  default     = true
}