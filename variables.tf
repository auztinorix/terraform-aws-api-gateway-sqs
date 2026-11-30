################################################################
# Global Context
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

variable "component" {
  description = "Component or domain name for the deployed resources (e.g. 'orders', 'notifications'). Used as part of the resource naming prefix."
  type        = string

  validation {
    condition     = can(regex("^[a-z]([a-z0-9-]{0,48}[a-z0-9])?$", var.component))
    error_message = "Component name must be 2-50 characters, start with a letter, lowercase letters, numbers and hyphens only."
  }
}

variable "tags" {
  description = "Global tags to apply to all resources. Merged with auto-generated tags (Environment, Project, ManagedBy)."
  type        = map(string)
  default     = {}
}

################################################################################
# Queue
################################################################################
variable "content_based_deduplication" {
  description = "Auto-dedup by message body (FIFO only)."
  type        = bool
  default     = false
}

variable "deduplication_scope" {
  description = "'queue' or 'messageGroup' (FIFO only)."
  type        = string
  default     = "queue"
}

variable "delay_seconds" {
  description = "Delivery delay (0-900s)."
  type        = number
  default     = 0
}

variable "fifo_queue" {
  description = "Enable FIFO ordering."
  type        = bool
  default     = false
}

variable "max_message_size" {
  description = "Max message size in bytes (1024-262144)."
  type        = number
  default     = 262144
}

variable "message_retention_seconds" {
  description = "Retention period (60-1209600s)."
  type        = number
  default     = 345600
}

variable "receive_wait_time_seconds" {
  description = "Long polling wait (0-20s)."
  type        = number
  default     = 0
}

variable "visibility_timeout_seconds" {
  description = "Invisibility window after read (0-43200s)."
  type        = number
  default     = 30
}

################################################################################
# Dead Letter Queue
################################################################################
variable "create_dead_letter_queue" {
  description = "Create a DLQ for failed messages."
  type        = bool
  default     = false
}

variable "max_receive_count" {
  description = "Receives before a message moves to the DLQ (only when create_dead_letter_queue is true)."
  type        = number
  default     = 5
}

################################################################################
# REST API Gateway
################################################################################
variable "api_description" {
  description = "Description of the REST API."
  type        = string
  default     = "REST API that sends messages to an SQS queue"
}

variable "api_endpoint_type" {
  description = "API Gateway endpoint type: EDGE, REGIONAL or PRIVATE."
  type        = string
  default     = "REGIONAL"

  validation {
    condition     = contains(["EDGE", "REGIONAL", "PRIVATE"], var.api_endpoint_type)
    error_message = "Endpoint type must be one of: EDGE, REGIONAL, PRIVATE."
  }
}

variable "api_routes" {
  description = <<-EOT
    Routes exposed by the REST API, keyed by path (without leading slash).
    - type "sqs":   POST that validates the body against schemas/<schema_file> and sends it to the SQS queue.
                    Requires model_name (alphanumeric, unique) and schema_file.
                    Optional message_group_id (FIFO only): literal or VTL expression, e.g.
                    "$util.urlEncode($input.path('$.transactionId'))". Defaults to api_message_group_id.
    - type "proxy": ANY method forwarded to backend_url. The key must end with "{proxy+}" (e.g. "{proxy+}" or "legacy/{proxy+}").
    - protected:    when true the route requires the x-api-key header; when false it is public.
  EOT
  type = map(object({
    type             = string
    protected        = optional(bool, true)
    model_name       = optional(string)
    schema_file      = optional(string)
    message_group_id = optional(string)
    backend_url      = optional(string)
  }))

  validation {
    condition     = length(var.api_routes) > 0
    error_message = "At least one route must be defined in api_routes."
  }

  validation {
    condition     = alltrue([for r in values(var.api_routes) : contains(["sqs", "proxy"], r.type)])
    error_message = "Route type must be 'sqs' or 'proxy'."
  }

  validation {
    condition = alltrue([
      for k, r in var.api_routes : r.type != "sqs" || (
        can(regex("^[a-z0-9][a-z0-9-]*$", k)) &&
        r.model_name != null && can(regex("^[A-Za-z0-9]+$", r.model_name)) &&
        r.schema_file != null
      )
    ])
    error_message = "'sqs' routes need a key of lowercase letters, numbers and hyphens (no slashes), an alphanumeric model_name and a schema_file."
  }

  validation {
    condition = alltrue([
      for k, r in var.api_routes : r.type != "proxy" || (
        can(regex("\\{proxy\\+\\}$", k)) &&
        r.backend_url != null && can(regex("^https?://", r.backend_url))
      )
    ])
    error_message = "'proxy' routes need a key ending in {proxy+} and a backend_url starting with http:// or https://."
  }

  validation {
    condition = (
      length([for r in values(var.api_routes) : r.model_name if r.type == "sqs"]) ==
      length(distinct([for r in values(var.api_routes) : r.model_name if r.type == "sqs"]))
    )
    error_message = "model_name must be unique across 'sqs' routes."
  }
}
variable "api_message_group_id" {
  description = "Default MessageGroupId sent to SQS (FIFO queues only) for 'sqs' routes that do not set message_group_id. Literal or VTL expression."
  type        = string
  default     = "default"
}

variable "api_response_template" {
  description = "VTL mapping template for the 200 integration response."
  type        = string
  default     = "$input.body"
}

variable "api_success_selection_pattern" {
  description = "Regex over the SQS HTTP status that maps the integration response to 200."
  type        = string
  default     = "2\\d{2}"
}

variable "api_quota_limit" {
  description = "Max requests per quota period for the usage plan."
  type        = number
  default     = 10000
}

variable "api_quota_period" {
  description = "Usage plan quota period: DAY, WEEK or MONTH."
  type        = string
  default     = "MONTH"

  validation {
    condition     = contains(["DAY", "WEEK", "MONTH"], var.api_quota_period)
    error_message = "Quota period must be one of: DAY, WEEK, MONTH."
  }
}

variable "api_throttling_burst_limit" {
  description = "Throttling burst limit for the stage and usage plan."
  type        = number
  default     = 50
}

variable "api_throttling_rate_limit" {
  description = "Throttling steady-state rate limit (requests per second) for the stage and usage plan."
  type        = number
  default     = 100
}

variable "api_logging_level" {
  description = "Execution logging level: OFF, ERROR or INFO."
  type        = string
  default     = "ERROR"

  validation {
    condition     = contains(["OFF", "ERROR", "INFO"], var.api_logging_level)
    error_message = "Logging level must be one of: OFF, ERROR, INFO."
  }
}

variable "api_log_retention_in_days" {
  description = "Retention in days for the access log group."
  type        = number
  default     = 30
}

variable "api_xray_tracing_enabled" {
  description = "Enable X-Ray tracing on the stage."
  type        = bool
  default     = false
}
