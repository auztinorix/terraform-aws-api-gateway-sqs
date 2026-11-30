output "queue_name" {
  description = "Name of the SQS queue."
  value       = module.queue.queue_name
}

output "queue_arn" {
  description = "ARN of the SQS queue."
  value       = module.queue.queue_arn
}

output "queue_url" {
  description = "URL of the SQS queue."
  value       = module.queue.queue_url
}

output "dead_letter_queue_arn" {
  description = "ARN of the dead letter queue (null when not created)."
  value       = module.queue.dead_letter_queue_arn
}

output "api_gateway_rest_api_id" {
  description = "ID of the REST API."
  value       = module.api_gateway.api_gateway_rest_api_id
}

output "api_gateway_invoke_url" {
  description = "Invoke URL of the stage."
  value       = module.api_gateway.api_gateway_rest_api_stage_invoke_url
}

output "api_gateway_endpoint_urls" {
  description = "Full URL of each route, keyed by the api_routes key."
  value = {
    for k, r in var.api_routes : k => "${module.api_gateway.api_gateway_rest_api_stage_invoke_url}/${k}"
  }
}

output "api_gateway_protected_routes" {
  description = "Routes that require the x-api-key header."
  value       = [for k, r in var.api_routes : k if r.protected]
}
