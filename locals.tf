locals {
  queue_name_prefix      = "${var.env}-${var.project}-${var.component}"
  queue_name             = "${local.queue_name_prefix}-sqs"
  dead_letter_queue_name = var.create_dead_letter_queue ? "${local.queue_name_prefix}-dlq-sqs" : null

  rest_api_name = "${var.env}-${var.project}-api-ag"

  # API Gateway - nombres de recursos asociados
  api_sqs_role_name         = "${local.queue_name_prefix}-apigw-sqs-role"
  api_cloudwatch_role_name  = "${var.env}-${var.project}-apigw-cloudwatch-role"
  api_access_log_group_name = "/aws/apigateway/${local.rest_api_name}"
  api_usage_plan_name       = "${local.rest_api_name}-usage-plan"
  api_key_name              = "${local.rest_api_name}-api-key"

  # Integración API Gateway -> SQS (acción SendMessage vía path de cuenta/cola)
  api_sqs_integration_uri = "arn:${data.aws_partition.current.partition}:apigateway:${data.aws_region.current.name}:sqs:path/${data.aws_caller_identity.current.account_id}/${module.queue.queue_name}"

  # Rutas del API. path_key ya va como string JSON (YAML válido) para soportar "{proxy+}".
  # Rutas SQS:
  # - Se quita "$schema" del JSON Schema porque los modelos de OpenAPI no lo usan.
  # - Cada ruta arma su request template. Las colas FIFO exigen MessageGroupId (el de la ruta o
  #   api_message_group_id); con content_based_deduplication no hace falta MessageDeduplicationId.
  api_sqs_routes = [
    for k, r in var.api_routes : {
      path_key   = jsonencode("/${k}")
      protected  = r.protected
      model_name = r.model_name
      model_schema = jsonencode({
        for sk, sv in jsondecode(file("${path.module}/schemas/${r.schema_file}")) : sk => sv if sk != "$schema"
      })
      request_template = jsonencode(join("&", compact([
        "Action=SendMessage",
        "MessageBody=$util.urlEncode($input.body)",
        var.fifo_queue ? "MessageGroupId=${coalesce(r.message_group_id, var.api_message_group_id)}" : "",
      ])))
    } if r.type == "sqs"
  ]

  # Rutas proxy: ANY hacia el backend; {proxy} se reenvía como path parameter
  api_proxy_routes = [
    for k, r in var.api_routes : {
      path_key    = jsonencode("/${k}")
      protected   = r.protected
      backend_uri = jsonencode("${trimsuffix(r.backend_url, "/")}/{proxy}")
    } if r.type == "proxy"
  ]

  # Se crea API key y usage plan solo si al menos una ruta está protegida
  api_key_required = anytrue([for r in values(var.api_routes) : r.protected])

  common_tags = merge(var.tags, {
    Environment = var.env
    Project     = var.project
    ManagedBy   = "terraform"
  })
}
