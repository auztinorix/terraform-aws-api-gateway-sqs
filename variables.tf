################################################################
# Global Context Variables
################################################################
variable "aws_profile" {
  description = "AWS CLI profile name from ~/.aws/credentials used to authenticate with AWS"
  type        = string

  validation {
    condition     = length(var.aws_profile) > 0
    error_message = "AWS profile must not be empty."
  }
}

variable "env" {
  description = "Deployment environment identifier (dev, qas, stg, prd). Used as prefix in resource naming."
  type        = string

  validation {
    condition     = can(regex("^(dev|qas|stg|prd)$", var.env))
    error_message = "Environment must be one of: dev, qas, stg, prd."
  }
}

variable "project" {
  description = "Project identifier (exactly 4 lowercase alphanumeric characters). Used as prefix in resource naming."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{3}$", var.project))
    error_message = "Project name must be exactly 4 characters, starting with a letter, lowercase alphanumeric only."
  }
}

variable "functionality" {
  description = "Functionality or domain name for the messaging resources (e.g. 'orders', 'notifications'). Used in resource naming."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,49}$", var.functionality))
    error_message = "Functionality name must be 2-50 characters, start with a letter, lowercase letters, numbers and hyphens only."
  }
}

variable "tags" {
  description = "Global tags to apply to all resources. Merged with auto-generated tags (Environment, Project, ManagedBy)."
  type        = map(string)
  default     = {}
}
