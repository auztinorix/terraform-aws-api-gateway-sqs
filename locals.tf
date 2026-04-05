locals {

  # Common tags applied to all resources
  common_tags = merge(var.tags, {
    Environment = var.env
    Project     = var.project
    ManagedBy   = "terraform"
  })
}
