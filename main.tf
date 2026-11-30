data "aws_region" "current" {}
data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

################################################################################
# SQS Queue
################################################################################
module "queue" {
  source  = "terraform-aws-modules/sqs/aws"
  version = "4.3.1" # Última 4.x; la 5.x requiere aws >= 6.0, incompatible con el módulo de API Gateway

  name       = local.queue_name
  fifo_queue = var.fifo_queue

  visibility_timeout_seconds  = var.visibility_timeout_seconds
  message_retention_seconds   = var.message_retention_seconds
  max_message_size            = var.max_message_size
  delay_seconds               = var.delay_seconds
  receive_wait_time_seconds   = var.receive_wait_time_seconds
  content_based_deduplication = var.fifo_queue ? var.content_based_deduplication : null
  deduplication_scope         = var.fifo_queue ? var.deduplication_scope : null

  create_dlq                    = var.create_dead_letter_queue
  dlq_name                      = local.dead_letter_queue_name
  dlq_message_retention_seconds = var.message_retention_seconds
  # Solo aplica con DLQ; sin DLQ el módulo crearía una redrive policy sin deadLetterTargetArn
  redrive_policy = var.create_dead_letter_queue ? {
    maxReceiveCount = var.max_receive_count
  } : {}
}

################################################################################
# IAM Role - API Gateway to SQS
################################################################################
module "api_gateway_sqs_role" {
  source  = "terraform-aws-modules/iam/aws//modules/iam-assumable-role"
  version = "5.60.0" # Última 5.x; la 6.x requiere aws >= 6.0, incompatible con el módulo de API Gateway

  create_role       = true
  role_name         = local.api_sqs_role_name
  role_requires_mfa = false # Lo asume un servicio, no una persona

  trusted_role_services = ["apigateway.amazonaws.com"]
  trusted_role_actions  = ["sts:AssumeRole"]

  # Mínimo privilegio: solo enviar mensajes a esta cola
  inline_policy_statements = [{
    sid       = "AllowSendMessageToQueue"
    effect    = "Allow"
    actions   = ["sqs:SendMessage"]
    resources = [module.queue.queue_arn]
  }]
}

################################################################################
# IAM Role - API Gateway to CloudWatch Logs
# El módulo de API Gateway siempre crea aws_api_gateway_account, que es un
# ajuste de toda la cuenta/región. Este rol es necesario para access y execution logs.
################################################################################
module "api_gateway_cloudwatch_role" {
  source  = "terraform-aws-modules/iam/aws//modules/iam-assumable-role"
  version = "5.60.0"

  create_role       = true
  role_name         = local.api_cloudwatch_role_name
  role_requires_mfa = false

  trusted_role_services = ["apigateway.amazonaws.com"]
  trusted_role_actions  = ["sts:AssumeRole"]

  custom_role_policy_arns = [
    "arn:${data.aws_partition.current.partition}:iam::aws:policy/service-role/AmazonAPIGatewayPushToCloudWatchLogs",
  ]
}

################################################################################
# REST API Gateway
################################################################################
module "api_gateway" {
  source  = "adamwshero/api-gateway/aws"
  version = "1.4.2"

  api_name      = local.rest_api_name
  description   = var.api_description
  endpoint_type = var.api_endpoint_type

  # Los valores se insertan con jsonencode: JSON es YAML válido y evita problemas
  # de escape con VTL ($, &, comillas) y de indentación con el schema.
  openapi_definition = templatefile("${path.module}/openapi.yaml.tpl", {
    api_name          = jsonencode(local.rest_api_name)
    api_description   = jsonencode(var.api_description)
    sqs_routes        = local.api_sqs_routes
    proxy_routes      = local.api_proxy_routes
    api_key_required  = local.api_key_required
    credentials_arn   = jsonencode(module.api_gateway_sqs_role.iam_role_arn)
    integration_uri   = jsonencode(local.api_sqs_integration_uri)
    response_template = jsonencode(var.api_response_template)
    success_pattern   = jsonencode(var.api_success_selection_pattern)
  })

  # Stage
  stage_names           = [var.env]
  cache_cluster_enabled = false
  xray_tracing_enabled  = var.api_xray_tracing_enabled

  # Logs
  cloudwatch_role_arn         = module.api_gateway_cloudwatch_role.iam_role_arn
  log_group_name              = local.api_access_log_group_name
  log_group_retention_in_days = var.api_log_retention_in_days
  access_log_format           = trimspace(file("${path.module}/log_format.json.tpl"))

  # Los method settings se crean fuera del módulo (ver aws_api_gateway_method_settings.this):
  # el módulo no los hace depender del stage y fallan con 404 si se crean antes que él.
  method_settings = {}

  # Sin resource policy: la API es pública y cada ruta se protege con API key según api_routes
  create_rest_api_policy = false

  # API key + usage plan (solo si alguna ruta está protegida)
  enable_api_key    = local.api_key_required
  create_usage_plan = local.api_key_required
  usage_plans = [{
    name         = local.api_usage_plan_name
    description  = "Usage plan for ${local.rest_api_name}"
    burst_limit  = var.api_throttling_burst_limit
    rate_limit   = var.api_throttling_rate_limit
    quota_limit  = var.api_quota_limit
    quota_offset = 0
    quota_period = var.api_quota_period
    stages       = [var.env]
  }]
  api_keys = [{
    name       = local.api_key_name
    key_type   = "API_KEY"
    usage_plan = local.api_usage_plan_name
  }]

  # Las políticas deben existir antes de que API Gateway use los roles
  depends_on = [
    module.api_gateway_sqs_role,
    module.api_gateway_cloudwatch_role,
  ]
}

################################################################################
# Stage method settings (métricas, logs de ejecución y throttling para */*)
# Se definen aquí y no en el módulo para garantizar que el stage exista antes.
################################################################################
resource "aws_api_gateway_method_settings" "this" {
  rest_api_id = module.api_gateway.api_gateway_rest_api_id
  stage_name  = var.env
  method_path = "*/*"

  settings {
    metrics_enabled        = true
    logging_level          = var.api_logging_level
    data_trace_enabled     = false
    throttling_burst_limit = var.api_throttling_burst_limit
    throttling_rate_limit  = var.api_throttling_rate_limit
    caching_enabled        = false
  }

  # El módulo no expone el nombre del stage como dependencia; se espera a todo el módulo
  depends_on = [module.api_gateway]
}
