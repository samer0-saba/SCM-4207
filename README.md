# SCM-4207

Assignment 4207 | Student 2124206 | namespace scm-4207 | .NET 10 / C#.

Inventory seed: 4207-R1=4227, 4207-R2=4232, 4207-R3=4237. R1 must always retain at least 2 units.

## Run locally
Requires .NET SDK 10.0.405. Set the same JWT_SECRET value in both terminals. Run the inventory service (gRPC h2c on 5101, authenticated REST on 5102):

$env:JWT_SECRET='replace-with-a-random-secret-of-32-characters-or-more'
dotnet run --project InventoryService

Run OrderService in another shell:

$env:JWT_SECRET='replace-with-a-random-secret-of-32-characters-or-more'
$env:INVENTORY_GRPC_URL='http://localhost:5101'
dotnet run --project OrderService --urls http://localhost:5100

The generated gRPC client and server use inventory.proto. Order create/update/cancel and SOAP availability call Inventory over gRPC. Inventory returns InvalidArgument, NotFound, ResourceExhausted, or AlreadyExists for invalid quantities, resources, insufficient stock, or duplicate release IDs. R1 reservations preserve two units.

Order CRUD is at /orders. Inventory CRUD is at port 5102 (/inventory and /inventory/{id}); inventory PUT/DELETE require admin. gRPC reserve/release/check are available on port 5101. OpenAPI JSON: http://localhost:5100/openapi.json. WebSocket: ws://localhost:5100/ws; send {"resourceId":"4207-R1"} with a Bearer token. SOAP: POST XML to /soap; WSDL: /soap?wsdl.

Generate bearer tokens with pwsh scripts/token.ps1 -Role user or admin after setting JWT_SECRET. PUT and DELETE require the admin role. Keep secrets in environment variables.

## Automated verification
Run pwsh scripts/test.ps1. It builds the solution, starts both services, then checks REST CRUD, the R1 boundary, insufficient gRPC reservation with unchanged stock, SOAP response and fault, WebSocket create/update/cancel notifications, JWT rejection, and admin authorization.

Run pwsh scripts/ci.ps1 for Release build and integration tests. Deployment is a separate gated stage: set JWT_SECRET and run pwsh scripts/ci.ps1 -Deploy. It builds tagged Docker images, applies the Kubernetes YAML, creates the namespace Secret from the environment, then waits for both rollouts. Deployment requires Docker and a configured kubectl context.

## Docker and Kubernetes
Build images manually from the repository root:

docker build -f InventoryService/Dockerfile -t scm-4207/inventory:1.0.0 .
docker build -f OrderService/Dockerfile -t scm-4207/order:1.0.0 .

The manifests in k8s/app.yaml use the inventory service DNS name and expose gRPC on port 5101 plus inventory REST on 5102. Never commit a live JWT secret.

Dependencies: Grpc.AspNetCore 2.71.0 and Grpc.Tools 2.71.0; generated code comes from inventory.proto. No external source code used.

