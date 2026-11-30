openapi: "3.0.1"
info:
  title: ${api_name}
  description: ${api_description}
  version: "1.0.0"

x-amazon-apigateway-api-key-source: HEADER

x-amazon-apigateway-request-validators:
  body-only:
    validateRequestBody: true
    validateRequestParameters: false

paths:
%{ for r in sqs_routes ~}
  ${r.path_key}:
    post:
      summary: Send the request body as a message to the SQS queue
      x-amazon-apigateway-request-validator: body-only
%{ if r.protected ~}
      security:
        - api_key: []
%{ endif ~}
      requestBody:
        required: true
        content:
          application/json:
            schema:
              $ref: "#/components/schemas/${r.model_name}"
      responses:
        "200":
          description: Message accepted by SQS
          content:
            application/json:
              schema:
                $ref: "#/components/schemas/Empty"
        "500":
          description: SQS integration error
          content:
            application/json:
              schema:
                $ref: "#/components/schemas/Empty"
      x-amazon-apigateway-integration:
        type: aws
        httpMethod: POST
        uri: ${integration_uri}
        credentials: ${credentials_arn}
        passthroughBehavior: never
        requestParameters:
          integration.request.header.Content-Type: "'application/x-www-form-urlencoded'"
        requestTemplates:
          application/json: ${r.request_template}
        responses:
          ${success_pattern}:
            statusCode: "200"
            responseTemplates:
              application/json: ${response_template}
          default:
            statusCode: "500"
            responseTemplates:
              application/json: "{\"message\": \"Error sending message to queue\"}"
%{ endfor ~}
%{ for r in proxy_routes ~}
  ${r.path_key}:
    x-amazon-apigateway-any-method:
%{ if r.protected ~}
      security:
        - api_key: []
%{ endif ~}
      parameters:
        - name: proxy
          in: path
          required: true
          schema:
            type: string
      responses:
        default:
          description: Response from the backend
      x-amazon-apigateway-integration:
        type: http_proxy
        httpMethod: ANY
        uri: ${r.backend_uri}
        passthroughBehavior: when_no_match
        requestParameters:
          integration.request.path.proxy: method.request.path.proxy
%{ endfor ~}

components:
%{ if api_key_required ~}
  securitySchemes:
    api_key:
      type: apiKey
      name: x-api-key
      in: header
%{ endif ~}
  schemas:
    Empty:
      type: object
%{ for r in sqs_routes ~}
    ${r.model_name}: ${r.model_schema}
%{ endfor ~}
