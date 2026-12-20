# Demo guide
Set the same JWT_SECRET to a random value in both service shells and the token-generation shell.

Terminal 1: set JWT_SECRET, then run dotnet run --project InventoryService
InventoryService exposes gRPC h2c on port 5101 and read-only/demo REST endpoints on port 5102.

Terminal 2:
$env:JWT_SECRET='use-the-same-random-value'
$env:INVENTORY_GRPC_URL='http://localhost:5101'
dotnet run --project OrderService --urls http://localhost:5100

Generate test tokens with pwsh scripts/token.ps1 -Role user or -Role admin. Run pwsh scripts/test.ps1 for executable REST, gRPC-backed inventory, SOAP, WebSocket, and authorization checks.

For Kubernetes, set JWT_SECRET and run pwsh scripts/ci.ps1 -Deploy after Docker and kubectl are installed and configured. The script creates the namespace Secret from the environment; no secret is stored in the manifest.

