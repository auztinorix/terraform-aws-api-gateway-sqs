terraform {
  required_providers {
    aws = {
      source = "hashicorp/aws"
      # Limitado por adamwshero/api-gateway 1.4.2 (aws >= 5.5.0, < 5.75.0)
      version = ">= 5.5.0, < 5.75.0"
    }
  }

  required_version = "~> 1.14"
}
