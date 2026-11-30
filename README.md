# Terraform AWS API Gateway → SQS

[![Terraform](https://img.shields.io/badge/Terraform-~%3E%201.14-623CE4?logo=terraform)](https://www.terraform.io/)
[![AWS Provider](https://img.shields.io/badge/AWS_Provider-%3E%3D%205.5%2C%20%3C%205.75-FF9900?logo=amazon-aws)](https://registry.terraform.io/providers/hashicorp/aws/latest)
[![API Gateway module](https://img.shields.io/badge/adamwshero%2Fapi--gateway-1.4.2-844FBA)](https://registry.terraform.io/modules/adamwshero/api-gateway/aws/latest)
[![SQS module](https://img.shields.io/badge/terraform--aws--modules%2Fsqs-4.3.1-844FBA)](https://registry.terraform.io/modules/terraform-aws-modules/sqs/aws/4.3.1)
[![IAM module](https://img.shields.io/badge/terraform--aws--modules%2Fiam-5.60.0-844FBA)](https://registry.terraform.io/modules/terraform-aws-modules/iam/aws/5.60.0)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

Proyecto de Terraform que expone una **REST API de Amazon API Gateway** que escribe directamente en una cola **Amazon SQS**, sin una función Lambda intermedia. Las rutas se declaran en la variable `api_routes` y pueden ser de dos tipos:

- **`sqs`**: `POST` que valida el body contra un JSON Schema y lo envía a la cola con `sqs:SendMessage`, usando un rol IAM de mínimo privilegio.
- **`proxy`**: cualquier método reenviado tal cual a un backend HTTP, que se encarga de validar.

Cada ruta puede ser **protegida** (exige API key) o **pública**, así que en la misma API conviven endpoints con y sin protección. Soporta colas **FIFO** y **Standard**, con cola de mensajes fallidos (DLQ) opcional.

Está construido sobre los módulos [adamwshero/api-gateway/aws](https://registry.terraform.io/modules/adamwshero/api-gateway/aws/latest), [terraform-aws-modules/sqs/aws](https://registry.terraform.io/modules/terraform-aws-modules/sqs/aws/latest) y [terraform-aws-modules/iam/aws](https://registry.terraform.io/modules/terraform-aws-modules/iam/aws/latest), en lugar de módulos locales. La definición de la API se genera en OpenAPI 3 a partir de `api_routes`.

---

## 🗂️ Qué crea

```mermaid
flowchart LR
    C[Cliente] -->|POST /fraud-alert con x-api-key| A[API Gateway]
    C -->|ANY /otra/ruta sin API key| A
    A -->|SendMessage| Q[SQS]
    A -->|HTTP proxy| B[Backend]
    Q -->|maxReceiveCount| D[SQS DLQ]
    Q --> W[Consumidor]
    A -.->|access logs| L[CloudWatch Logs]

    style A fill:#A166FF
    style Q fill:#527FFF
    style D fill:#527FFF
    style L fill:#FF4F8B
```

| Recurso | Cantidad | Módulo | Detalle |
|---|---|---|---|
| `aws_sqs_queue` | 1 | `module.queue` | Cola principal, FIFO o Standard, cifrado SSE-SQS |
| `aws_sqs_queue` (DLQ) | 0 o 1 | `module.queue` | Solo si `create_dead_letter_queue = true` |
| `aws_sqs_queue_redrive_policy` / `redrive_allow_policy` | 0 o 1 c/u | `module.queue` | Envía a la DLQ tras `max_receive_count` recepciones |
| `aws_iam_role` + `aws_iam_role_policy` | 1 | `module.api_gateway_sqs_role` | API Gateway asume el rol; solo permite `sqs:SendMessage` sobre la cola |
| `aws_iam_role` + `aws_iam_role_policy_attachment` | 1 | `module.api_gateway_cloudwatch_role` | Política `AmazonAPIGatewayPushToCloudWatchLogs` |
| `aws_api_gateway_rest_api` | 1 | `module.api_gateway` | Se construye desde `openapi.yaml.tpl` con las rutas de `api_routes`: por cada ruta `sqs`, un `POST` con validador, modelo e integración con SQS; por cada ruta `proxy`, un `ANY` con integración `http_proxy` |
| `aws_api_gateway_deployment` + `aws_api_gateway_stage` | 1 | `module.api_gateway` | Stage con el nombre de `env` |
| `aws_api_gateway_method_settings` | 1 | raíz (`main.tf`) | Métricas, logs de ejecución y throttling para `*/*`. Se crea fuera del módulo para que espere al stage |
| `aws_api_gateway_account` | 1 | `module.api_gateway` | Asocia el rol de CloudWatch a API Gateway (ajuste de toda la región) |
| `aws_cloudwatch_log_group` | 1 | `module.api_gateway` | Access logs del stage |
| `aws_api_gateway_api_key`, `usage_plan`, `usage_plan_key` | 0 o 1 c/u | `module.api_gateway` | Solo si alguna ruta de `api_routes` tiene `protected = true` |

### Estructura

```
.
├── main.tf               # Módulos SQS, IAM y API Gateway, y method settings del stage
├── locals.tf             # Convención de nombres, rutas y plantillas de request por ruta, tags comunes
├── variables.tf          # Variables de entrada con validaciones
├── outputs.tf            # URLs de las rutas y ARNs de la API y la cola
├── providers.tf          # Provider AWS (perfil y default_tags)
├── versions.tf           # Versiones de Terraform y provider
├── openapi.yaml.tpl      # Plantilla OpenAPI 3: genera las rutas sqs y proxy
├── log_format.json.tpl   # Formato JSON de los access logs
├── schemas/
│   └── fraud-alert-schema.json  # JSON Schema que valida el body de POST /fraud-alert
├── environment-vars/
│   └── dev.tfvars.example       # Ejemplo de variables (copiar a dev.tfvars)
├── .gitignore            # Excluye state, .terraform/ y *.tfvars
├── LICENSE               # Licencia MIT
└── README.md             # Esta documentación
```

### Convención de nombres

| Recurso | Patrón | Ejemplo |
|---|---|---|
| Cola Standard | `{env}-{project}-{component}-sqs` | `dev-demo-notifications-sqs` |
| Cola FIFO | igual, con sufijo `.fifo` | `dev-demo-notifications-sqs.fifo` |
| DLQ | `{env}-{project}-{component}-dlq-sqs` (+ `.fifo`) | `dev-demo-notifications-dlq-sqs.fifo` |
| REST API | `{env}-{project}-api-ag` | `dev-demo-api-ag` |
| Rol API Gateway → SQS | `{env}-{project}-{component}-apigw-sqs-role` | `dev-demo-notifications-apigw-sqs-role` |
| Rol API Gateway → CloudWatch | `{env}-{project}-apigw-cloudwatch-role` | `dev-demo-apigw-cloudwatch-role` |
| Log group | `/aws/apigateway/{rest-api}` | `/aws/apigateway/dev-demo-api-ag` |
| API key / usage plan | `{rest-api}-api-key` / `{rest-api}-usage-plan` | `dev-demo-api-ag-api-key` |

El módulo SQS añade el sufijo `.fifo` automáticamente. Todos los recursos reciben los tags `Environment`, `Project` y `ManagedBy = terraform` mediante `default_tags` del provider, más los que indiques en `tags`.

---

## 📋 Requisitos

| Herramienta | Versión |
|---|---|
| [Terraform](https://developer.hashicorp.com/terraform/install) | `~> 1.14` |
| Provider `hashicorp/aws` | `>= 5.5.0, < 5.75.0` (límite que impone `adamwshero/api-gateway` 1.4.2) |
| [AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) | 2.x (para autenticarte y probar) |
| `curl` y `jq` | Cualquiera (para probar los endpoints) |

Necesitas un perfil de AWS configurado en `~/.aws/credentials` o `~/.aws/config`, con una región definida. El proyecto lo usa mediante la variable `aws_profile`.

Permisos mínimos de la identidad que ejecuta Terraform: crear, modificar, leer y borrar colas SQS (`sqs:CreateQueue`, `sqs:SetQueueAttributes`, `sqs:TagQueue`), roles IAM (`iam:CreateRole`, `iam:PutRolePolicy`, `iam:AttachRolePolicy`, `iam:PassRole`), recursos de API Gateway (`apigateway:GET`, `POST`, `PUT`, `PATCH`, `DELETE` sobre `/restapis/*`, `/apikeys/*`, `/usageplans/*` y `/account`) y log groups (`logs:CreateLogGroup`, `logs:PutRetentionPolicy`), con sus equivalentes de lectura y borrado.

---

## ⚡ Inicio rápido

```bash
# 1. Clonar el repositorio
git clone https://github.com/auztinorix/terraform-aws-api-gateway-sqs.git
cd terraform-aws-api-gateway-sqs

# 2. Configurar variables
cp environment-vars/dev.tfvars.example environment-vars/dev.tfvars
# Edita dev.tfvars: aws_profile, project, component y api_routes (incluido el backend_url del proxy)

# 3. Inicializar Terraform
terraform init

# 4. Planificar cambios
terraform plan  -var-file="environment-vars/dev.tfvars"

# 5. Desplegar infraestructura
terraform apply -var-file="environment-vars/dev.tfvars"
```

Los archivos `*.tfvars` están en `.gitignore`. Solo se versiona el `.example`.

---

## 🛣️ Rutas: protegidas y públicas

Cada entrada de `api_routes` es una ruta del API. La clave es el path sin `/` inicial.

| Tipo | Método | Integración | Uso típico |
|---|---|---|---|
| `sqs` | `POST` | AWS (`SendMessage`) con validación del body | Recibir eventos y encolarlos sin backend |
| `proxy` | `ANY` | `http_proxy` hacia `backend_url/{proxy}` | Exponer un backend existente que valida por su cuenta |

La protección se decide por ruta con `protected`:

- `protected = true` (por defecto): la ruta exige el header `x-api-key`, y la API key queda asociada al usage plan del stage.
- `protected = false`: la ruta es pública. API Gateway solo aplica el throttling del stage.

La API key y el usage plan se crean solo si al menos una ruta está protegida.

**Precedencia.** API Gateway resuelve primero las rutas estáticas. Con `fraud-alert` y `{proxy+}` definidas:

| Petición | Ruta que la atiende |
|---|---|
| `POST /fraud-alert` | `fraud-alert` (SQS, protegida) |
| `GET /fraud-alert` | `{proxy+}`, porque `fraud-alert` solo define `POST` y el proxy acepta `ANY` |
| `GET /users/1` | `{proxy+}` (backend, pública) |
| `GET /` | Ninguna: `{proxy+}` no cubre la raíz y API Gateway responde `403 Missing Authentication Token` |

Las rutas proxy pueden ir bajo un prefijo, por ejemplo `"legacy/{proxy+}"`, y se pueden declarar varias hacia backends distintos.

---

## 🔧 Ejemplos de configuración

Los ejemplos usan el mismo caso que [`environment-vars/dev.tfvars.example`](environment-vars/dev.tfvars.example): proyecto `demo`, componente `notifications` y el endpoint `POST /fraud-alert`, que valida el body con [`schemas/fraud-alert-schema.json`](schemas/fraud-alert-schema.json).

### FIFO con DLQ, ruta protegida y proxy público

Versión resumida de `dev.tfvars.example`:

```hcl
aws_profile = "default"
env         = "dev"
project     = "demo" # exactamente 4 caracteres
component   = "notifications"

# Cola
fifo_queue                  = true
content_based_deduplication = true # la plantilla no envía MessageDeduplicationId
deduplication_scope         = "messageGroup"

create_dead_letter_queue = true
max_receive_count        = 3

# API
api_endpoint_type    = "REGIONAL"
api_message_group_id = "default" # MessageGroupId para rutas sqs sin message_group_id

api_routes = {
  # Protegida con API key: valida el body y lo envía a SQS
  "fraud-alert" = {
    type             = "sqs"
    protected        = true
    model_name       = "FraudAlertModel"
    schema_file      = "fraud-alert-schema.json"
    message_group_id = "$util.urlEncode($input.path('$.transactionId'))" # opcional
  }
  # Pública: reenvía cualquier método al backend, que valida por su cuenta
  "{proxy+}" = {
    type        = "proxy"
    protected   = false
    backend_url = "https://backend.example.com"
  }
}
```

### Standard sin DLQ, solo la ruta SQS

En una cola Standard la plantilla de request deja de enviar `MessageGroupId` automáticamente, y `message_group_id` se ignora:

```hcl
aws_profile = "default"
env         = "dev"
project     = "demo"
component   = "notifications"

fifo_queue               = false
create_dead_letter_queue = false

api_routes = {
  "fraud-alert" = {
    type        = "sqs"
    model_name  = "FraudAlertModel"
    schema_file = "fraud-alert-schema.json"
  }
}
```

### Validar otro tipo de mensaje

1. Agrega tu JSON Schema (draft 4) en `schemas/`, por ejemplo `schemas/order-schema.json`.
2. Agrega una entrada en `api_routes`:

   ```hcl
   "orders" = {
     type             = "sqs"
     model_name       = "OrderModel"
     schema_file      = "order-schema.json"
     message_group_id = "$util.urlEncode($input.path('$.customerId'))" # FIFO, opcional
   }
   ```

Todas las rutas `sqs` envían a la misma cola. Cada una necesita un `model_name` único y no puede llamarse `Empty`, que ya usa la plantilla. La clave `$schema` del archivo se elimina al generar la definición OpenAPI.

---

## 📥 Variables de entrada

### Contexto global

| Variable | Tipo | Por defecto | Descripción |
|---|---|---|---|
| `aws_profile` | `string` | requerida | Perfil de AWS CLI |
| `env` | `string` | requerida | `dev`, `qas`, `stg` o `prd`. También es el nombre del stage |
| `project` | `string` | requerida | 4 caracteres, empieza con letra, minúsculas y números |
| `component` | `string` | requerida | Componente o dominio (p. ej. `notifications`). 2 a 50 caracteres, minúsculas, números y guiones; empieza con letra y no termina en guion |
| `tags` | `map(string)` | `{}` | Tags adicionales |

### Cola SQS

| Variable | Tipo | Por defecto | Rango o valores |
|---|---|---|---|
| `fifo_queue` | `bool` | `false` | |
| `content_based_deduplication` | `bool` | `false` | Solo FIFO. Debe ser `true` en FIFO, porque la plantilla no envía `MessageDeduplicationId` |
| `deduplication_scope` | `string` | `queue` | `queue` o `messageGroup` (solo FIFO) |
| `visibility_timeout_seconds` | `number` | `30` | 0 a 43200 |
| `message_retention_seconds` | `number` | `345600` (4 días) | 60 a 1209600. También aplica a la DLQ |
| `max_message_size` | `number` | `262144` | 1024 a 262144 |
| `delay_seconds` | `number` | `0` | 0 a 900 |
| `receive_wait_time_seconds` | `number` | `0` | 0 a 20 (20 = long polling) |
| `create_dead_letter_queue` | `bool` | `false` | Crea la DLQ y su redrive policy |
| `max_receive_count` | `number` | `5` | Recepciones antes de mover el mensaje a la DLQ |

### REST API Gateway

| Variable | Tipo | Por defecto | Descripción |
|---|---|---|---|
| `api_description` | `string` | `REST API that sends messages to an SQS queue` | Descripción de la API |
| `api_endpoint_type` | `string` | `REGIONAL` | `EDGE` o `REGIONAL`. La variable acepta `PRIVATE`, pero el proyecto no crea la resource policy que una API privada necesita |
| `api_routes` | `map(object)` | requerida | Rutas del API, con clave = path sin `/` inicial. Ver la tabla siguiente |
| `api_message_group_id` | `string` | `default` | `MessageGroupId` por defecto (solo FIFO) para las rutas `sqs` que no definen `message_group_id`. Literal o expresión VTL |
| `api_response_template` | `string` | `$input.body` | Plantilla VTL de la respuesta 200 de todas las rutas `sqs` |
| `api_success_selection_pattern` | `string` | `2\d{2}` | Regex sobre el status de SQS que se mapea a 200 en todas las rutas `sqs` |
| `api_quota_limit` | `number` | `10000` | Peticiones por periodo del usage plan |
| `api_quota_period` | `string` | `MONTH` | `DAY`, `WEEK` o `MONTH` |
| `api_throttling_burst_limit` | `number` | `50` | Burst del stage y del usage plan |
| `api_throttling_rate_limit` | `number` | `100` | Peticiones por segundo del stage y del usage plan |
| `api_logging_level` | `string` | `ERROR` | Logs de ejecución: `OFF`, `ERROR` o `INFO` |
| `api_log_retention_in_days` | `number` | `30` | Retención del log group de access logs. Debe ser un valor aceptado por CloudWatch (1, 3, 5, 7, 14, 30, 60, 90...) |
| `api_xray_tracing_enabled` | `bool` | `false` | Activa X-Ray en el stage |

#### Campos de cada entrada de `api_routes`

| Campo | Aplica a | Por defecto | Descripción |
|---|---|---|---|
| `type` | todas | requerido | `sqs` (POST que envía a la cola) o `proxy` (ANY hacia un backend) |
| `protected` | todas | `true` | `true` exige `x-api-key`; `false` deja la ruta pública |
| `model_name` | `sqs` | requerido | Nombre alfanumérico del modelo, único entre rutas |
| `schema_file` | `sqs` | requerido | JSON Schema dentro de `schemas/` |
| `message_group_id` | `sqs` | `api_message_group_id` | `MessageGroupId` de la ruta (solo FIFO). Literal o VTL, p. ej. `$util.urlEncode($input.path('$.transactionId'))` |
| `backend_url` | `proxy` | requerido | URL base del backend (`http://` o `https://`). La clave de la ruta debe terminar en `{proxy+}` |

Las claves de las rutas `sqs` solo admiten minúsculas, números y guiones, sin `/`.

## 📤 Salidas

| Salida | Descripción |
|---|---|
| `api_gateway_endpoint_urls` | Mapa con la URL de cada ruta, p. ej. `fraud-alert` → `https://<id>.execute-api.<region>.amazonaws.com/dev/fraud-alert` |
| `api_gateway_protected_routes` | Lista de rutas que exigen `x-api-key` |
| `api_gateway_invoke_url` | URL del stage |
| `api_gateway_rest_api_id` | ID de la REST API |
| `queue_name`, `queue_arn`, `queue_url` | Datos de la cola principal |
| `dead_letter_queue_arn` | ARN de la DLQ (`null` si no se crea) |

```bash
terraform output api_gateway_endpoint_urls
```

---

## 🎓 Probar el flujo

El módulo de API Gateway no expone el valor de la API key como salida. Obtenlo con la CLI:

```bash
API_KEY=$(aws apigateway get-api-keys --include-values \
  --name-query "dev-demo-api-ag-api-key" \
  --query 'items[0].value' --output text)

ENDPOINT=$(terraform output -json api_gateway_endpoint_urls | jq -r '."fraud-alert"')
STAGE_URL=$(terraform output -raw api_gateway_invoke_url)
```

### Ruta protegida (SQS)

```bash
curl -i -X POST "$ENDPOINT" \
  -H "Content-Type: application/json" \
  -H "x-api-key: $API_KEY" \
  -d '{"transactionId":"TX-001","amount":1500,"userId":"USR-42","alertType":"high_amount"}'
```

| Caso | Status | Motivo |
|---|---|---|
| Body válido y API key correcta | `200` | SQS aceptó el mensaje; el body es la respuesta de `SendMessage` |
| Falta un campo requerido o `alertType` no está en el enum | `400` | El validador de API Gateway rechaza el body antes de llegar a SQS |
| Sin `x-api-key` o key inválida | `403` | La ruta exige API key |
| Se supera el throttling o la cuota | `429` | Límites del stage o del usage plan |
| SQS devuelve error | `500` | `{"message": "Error sending message to queue"}` |

Leer el mensaje de la cola:

```bash
aws sqs receive-message --queue-url "$(terraform output -raw queue_url)" \
  --attribute-names MessageGroupId --wait-time-seconds 20
```

En FIFO, `MessageGroupId` muestra el valor que se tomó del body (p. ej. `TX-001`).

### Ruta pública (proxy)

```bash
# Sin API key: la petición llega al backend como <backend_url>/users/1
curl -i "$STAGE_URL/users/1"
```

| Caso | Status | Motivo |
|---|---|---|
| El backend responde | El del backend | `http_proxy` devuelve la respuesta del backend sin transformarla |
| El backend no responde a tiempo | `504` | API Gateway corta la integración a los 29 s |
| El backend no es alcanzable o falla la conexión | `502` | Error de integración |
| Path sin ruta (p. ej. `/`) | `403` | `Missing Authentication Token`: API Gateway no encontró la ruta |

---

## ⚠️ Reglas importantes

- En colas **FIFO**, cada ruta `sqs` envía el `MessageGroupId` de su `message_group_id` o, si no lo define, `api_message_group_id`. Un valor fijo (p. ej. `default`) da orden total pero SQS procesa los mensajes de uno en uno. Para paralelismo, toma el grupo de un campo del body con `$util.urlEncode($input.path('$.<campo>'))`. Ese campo debe ser requerido en el schema y cumplir el formato de SQS (hasta 128 caracteres alfanuméricos o de puntuación); si no, SQS rechaza el mensaje y la API responde `500`.
- Con FIFO y `content_based_deduplication = false`, SQS exige `MessageDeduplicationId`, y la plantilla actual no lo envía. Mantén la deduplicación por contenido activada o amplía la plantilla en `locals.tf`.
- Con `content_based_deduplication = true`, dos bodies idénticos dentro de 5 minutos cuentan como duplicados: SQS responde `200` pero entrega solo el primero.
- El body se envía a SQS tal cual llega (`$util.urlEncode($input.body)`). El tamaño máximo lo fija `max_message_size`.
- Las rutas se cambian en `api_routes`. La forma de cada tipo de ruta (validación, respuestas, integración) vive en `openapi.yaml.tpl`. No agregues recursos `aws_api_gateway_*` sueltos sobre esta API: el módulo importa el OpenAPI en modo `overwrite` y los borraría.

---

## 🔒 Seguridad

- La integración con SQS usa un rol IAM que solo permite `sqs:SendMessage` sobre la cola creada. El rol no exige MFA porque lo asume el servicio `apigateway.amazonaws.com`.
- Las rutas con `protected = true` exigen API key y quedan sujetas al usage plan. La API key identifica y limita al cliente, pero no es un mecanismo de autenticación fuerte; para producción considera IAM, Cognito o un authorizer Lambda.
- Las rutas con `protected = false` son públicas: cualquiera puede invocarlas y solo las limita el throttling del stage. El backend detrás de un proxy debe autenticar y validar las peticiones. Considera asociar WAF a la API.
- Una ruta `proxy` reenvía al backend los headers y el body que envía el cliente.
- API Gateway rechaza los bodies que no cumplen el JSON Schema antes de llegar a SQS.
- SQS usa el cifrado administrado por el servicio (SSE-SQS).
- Los access logs no registran el body ni los headers, solo metadatos de la petición. `data_trace_enabled` está desactivado para no volcar payloads en los logs de ejecución.
- No hay credenciales en el código. La autenticación usa perfiles de AWS.

---

## 🚧 Limitaciones

- El provider AWS está limitado a `< 5.75.0` por `adamwshero/api-gateway` 1.4.2. Por eso los módulos SQS e IAM están fijados en sus últimas versiones compatibles (4.3.1 y 5.60.0); sus versiones más nuevas exigen el provider 6.x.
- El módulo de API Gateway crea `aws_api_gateway_account`, que fija el rol de CloudWatch para **todas** las APIs de la cuenta en esa región. Si ya tienes otro rol configurado, este lo reemplaza.
- El módulo redespliega la API en cada `apply` (usa `timestamp()`), así que el plan siempre muestra cambios en el deployment y el stage.
- El módulo no hace depender los method settings del stage. Por eso se definen en `main.tf` con `depends_on = [module.api_gateway]` y `method_settings = {}` en el módulo.
- El nombre de la REST API no incluye `component`: solo cabe una API por combinación de `env` y `project` en la cuenta.
- Todas las rutas `sqs` envían a la misma cola y comparten `api_response_template` y `api_success_selection_pattern`.
- Las rutas `sqs` solo definen `POST`. Otros métodos sobre ese path caen en `{proxy+}` si existe, en lugar de responder `405`.
- `{proxy+}` no cubre la raíz `/`.
- `api_endpoint_type = "PRIVATE"` no está soportado: falta la resource policy y la asociación con VPC endpoints.
- No crea alarmas de CloudWatch, dominio personalizado ni asociación con WAF (el módulo soporta los dos últimos, pero el proyecto no los expone).
- El estado de Terraform es local. Configura un backend remoto para trabajo en equipo.
- La raíz declara el provider y requiere `aws_profile`, así que no está pensada para usarse como módulo desde otro proyecto.

---

## 🧹 Limpieza

```bash
# Ver qué se va a destruir
terraform plan -destroy -var-file="environment-vars/dev.tfvars"

# Destruir (pide confirmación)
terraform destroy -var-file="environment-vars/dev.tfvars"
```

💡 API Gateway y SQS cobran por petición, no por tenerlos creados. CloudWatch Logs cobra por ingesta y almacenamiento, según `api_log_retention_in_days`. Aun así, destruye los entornos de prueba al terminar para no dejar recursos huérfanos ni mensajes retenidos en las colas.

---

## 🆘 Problemas frecuentes

| Síntoma | Qué revisar |
|---|---|
| `403 Forbidden` con API key | La key debe estar asociada al usage plan del stage. Tras el primer `apply` puede tardar unos segundos en propagarse. |
| `403 Missing Authentication Token` | El path no coincide con ninguna ruta (p. ej. `/` o una ruta sin proxy). Revisa `terraform output api_gateway_endpoint_urls`. |
| `400 Invalid request body` | El body no cumple `schemas/<archivo>.json`. Revisa campos requeridos y valores del enum. |
| `500` en el `POST` | En CloudWatch revisa los logs de ejecución (`API-Gateway-Execution-Logs_<id>/<stage>`). Suele ser una cola FIFO sin `MessageGroupId` o `MessageDeduplicationId`, o un `MessageGroupId` tomado del body que no cumple el formato de SQS. |
| `502` o `504` en una ruta proxy | El backend de `backend_url` no responde o tarda más de 29 s. |
| `GET /fraud-alert` responde el backend | Es esperado: la ruta `sqs` solo define `POST` y el resto de métodos cae en `{proxy+}`. |
| `NotFoundException: Invalid stage identifier specified` al aplicar | Los method settings se intentaron crear antes que el stage. El proyecto ya lo evita con `depends_on`; si aparece en un state antiguo, vuelve a ejecutar `terraform apply`. |
| `CloudWatch Logs role ARN must be set in account settings` | El rol de CloudWatch aún no se propagó. Vuelve a ejecutar `terraform apply`. |
| Error de versión del provider en `init` | El proyecto exige `hashicorp/aws >= 5.5.0, < 5.75.0`. Ejecuta `terraform init -upgrade`. |
| El plan siempre muestra cambios | Es esperado: el módulo de API Gateway redespliega en cada `apply`. |
| Error de validación al planificar | `project` debe tener 4 caracteres, `env` ser `dev`, `qas`, `stg` o `prd`, y las claves de `api_routes` ir sin `/` inicial. Las rutas `sqs` necesitan `model_name` y `schema_file`, y las `proxy` una clave que termine en `{proxy+}` y un `backend_url`. |

---

## 🌟 Contribuir y agradecimientos

Si este proyecto te ayudó, considera:

- ⭐ Darle una estrella en GitHub
- 🐦 Compartirlo en redes sociales
- 📝 Escribir sobre tu experiencia
- 🤝 Contribuir con mejoras mediante issues o pull requests en [GitHub](https://github.com/auztinorix/terraform-aws-api-gateway-sqs)

Soporte y contacto: [fernandez.casasola.steven@gmail.com](mailto:fernandez.casasola.steven@gmail.com)

Este proyecto se apoya en los módulos [terraform-aws-modules/sqs](https://github.com/terraform-aws-modules/terraform-aws-sqs) y [terraform-aws-modules/iam](https://github.com/terraform-aws-modules/terraform-aws-iam), mantenidos por [Anton Babenko](https://github.com/antonbabenko) y sus colaboradores, y en [adamwshero/terraform-aws-api-gateway](https://github.com/adamwshero/terraform-aws-api-gateway). Gracias por su trabajo.

**Creado con ❤️ para la comunidad AWS por [Auztinorix](https://github.com/auztinorix)**

---

## 📄 Licencia

MIT. Ver [LICENSE](LICENSE).

---

<div align="center">

[![GitHub Stars](https://img.shields.io/github/stars/auztinorix/terraform-aws-api-gateway-sqs?style=social)](https://github.com/auztinorix/terraform-aws-api-gateway-sqs)
[![GitHub Forks](https://img.shields.io/github/forks/auztinorix/terraform-aws-api-gateway-sqs?style=social)](https://github.com/auztinorix/terraform-aws-api-gateway-sqs/fork)

[⬆️ Volver arriba](#terraform-aws-api-gateway--sqs)

</div>
