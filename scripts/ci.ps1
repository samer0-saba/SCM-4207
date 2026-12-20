param([switch]$Deploy)
$ErrorActionPreference='Stop'
$root=Resolve-Path (Join-Path $PSScriptRoot '..')
dotnet build (Join-Path $root 'SCM4207.slnx') -c Release
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
pwsh -NoProfile -File (Join-Path $PSScriptRoot 'test.ps1') -SkipBuild
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
Write-Host 'Build and integration tests passed.'
if($Deploy){
  if(-not $env:JWT_SECRET){throw 'Set JWT_SECRET for Kubernetes deployment.'}
  docker build -f (Join-Path $root 'InventoryService/Dockerfile') -t scm-4207/inventory:1.0.0 $root
  if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
  docker build -f (Join-Path $root 'OrderService/Dockerfile') -t scm-4207/order:1.0.0 $root
  if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
  kubectl apply -f (Join-Path $root 'k8s/app.yaml')
  if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
  kubectl create secret generic scm-auth -n scm-4207 --from-literal="JWT_SECRET=$env:JWT_SECRET" --dry-run=client -o yaml | kubectl apply -f -
  if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
  kubectl rollout restart deployment/inventory deployment/order -n scm-4207
  if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
  kubectl rollout status deployment/inventory -n scm-4207
  if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
  kubectl rollout status deployment/order -n scm-4207
  if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
}
