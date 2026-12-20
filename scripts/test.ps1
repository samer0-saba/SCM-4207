param([switch]$SkipBuild)
$ErrorActionPreference='Stop'
$root=Resolve-Path (Join-Path $PSScriptRoot '..')
if(-not $SkipBuild){
  dotnet build (Join-Path $root 'SCM4207.slnx') -c Release
  if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
}
$env:JWT_SECRET=[Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
$env:JWT_ISSUER='SCM-4207'
$env:JWT_AUDIENCE='SCM-4207'
$env:INVENTORY_GRPC_URL='http://localhost:5101'
$env:ASPNETCORE_URLS='http://localhost:5100'
$inventory=$null
$order=$null
function Assert($ok,$message){if(-not $ok){throw "FAIL: $message"};Write-Host "PASS: $message"}
function InvRead($path,$token){Invoke-RestMethod -Uri "http://localhost:5102$path" -Headers @{Authorization="Bearer $token"}}
function InvApi($method,$path,$token,$body=$null){
  $a=@{Method=$method;Uri="http://localhost:5102$path";Headers=@{Authorization="Bearer $token"};SkipHttpErrorCheck=$true}
  if($null -ne $body){$a.ContentType='application/json';$a.Body=($body|ConvertTo-Json -Compress)}
  Invoke-WebRequest @a
}
function Api($method,$path,$token,$body=$null){
  $headers=@{};if($token){$headers.Authorization="Bearer $token"}
  $a=@{Method=$method;Uri="http://localhost:5100$path";Headers=$headers;SkipHttpErrorCheck=$true}
  if($null -ne $body){$a.ContentType='application/json';$a.Body=($body|ConvertTo-Json -Compress)}
  Invoke-WebRequest @a
}
try {
  $inventory=Start-Process dotnet -ArgumentList 'InventoryService/bin/Release/net10.0/InventoryService.dll' -WorkingDirectory $root -PassThru -WindowStyle Hidden
  Start-Sleep -Seconds 2
  $order=Start-Process dotnet -ArgumentList 'OrderService/bin/Release/net10.0/OrderService.dll' -WorkingDirectory $root -PassThru -WindowStyle Hidden
  $ready=$false
  for($i=0;$i -lt 30;$i++){try{$probe=Invoke-WebRequest http://localhost:5102/inventory -SkipHttpErrorCheck;if($probe.StatusCode -eq 401){$ready=$true;break}}catch{Start-Sleep -Milliseconds 500}}
  Assert $ready 'both services started'
  $user=& (Join-Path $PSScriptRoot 'token.ps1') -Role user
  $admin=& (Join-Path $PSScriptRoot 'token.ps1') -Role admin
  Assert ((InvRead '/inventory/4207-R1' $user).remaining -eq 4227) 'seed capacity'
  Assert ((InvApi PUT '/inventory/4207-R1' $admin @{resourceId='4207-R1';remaining=1}).StatusCode -eq 400) 'Inventory REST enforces R1 floor'
  Assert ((InvRead '/inventory/4207-R1' $user).remaining -eq 4227) 'rejected R1 update leaves capacity unchanged'
  Assert ((Invoke-WebRequest http://localhost:5102/inventory -SkipHttpErrorCheck).StatusCode -eq 401) 'Inventory REST requires JWT'
  $newInv=InvApi POST '/inventory' $user @{resourceId='4207-T1';remaining=10}
  Assert ($newInv.StatusCode -eq 201 -and (InvRead '/inventory/4207-T1' $user).remaining -eq 10) 'Inventory REST create and read'
  Assert ((InvApi PUT '/inventory/4207-T1' $user @{resourceId='4207-T1';remaining=11}).StatusCode -eq 403) 'Inventory PUT is admin-only'
  Assert ((InvApi PUT '/inventory/4207-T1' $admin @{resourceId='4207-T1';remaining=12}).StatusCode -eq 200) 'Inventory REST update'
  Assert ((InvApi DELETE '/inventory/4207-T1' $user).StatusCode -eq 403) 'Inventory DELETE is admin-only'
  Assert ((InvApi DELETE '/inventory/4207-T1' $admin).StatusCode -eq 204) 'Inventory REST delete'
  Assert ((Api GET '/orders' '').StatusCode -eq 401) 'Order REST requires JWT'
  Assert ((Api GET '/orders' 'invalid.token.value').StatusCode -eq 401) 'invalid JWT rejected'
  $created=Api POST '/orders' $user @{resourceId='4207-R1';quantity=4225}
  Assert ($created.StatusCode -eq 201) 'REST create at R1 boundary'
  $id=($created.Content|ConvertFrom-Json).id
  Assert ((InvRead '/inventory/4207-R1' $user).remaining -eq 2) 'R1 retains exactly two units'
  Assert ((Api POST '/orders' $user @{resourceId='4207-R1';quantity=1}).StatusCode -eq 409) 'gRPC rejects below R1 boundary'
  Assert ((InvRead '/inventory/4207-R1' $user).remaining -eq 2) 'failed R1 reservation leaves inventory unchanged'
  $r2=(InvRead '/inventory/4207-R2' $user).remaining
  Assert ((Api POST '/orders' $user @{resourceId='4207-R2';quantity=4233}).StatusCode -eq 409) 'gRPC rejects insufficient inventory'
  Assert ((InvRead '/inventory/4207-R2' $user).remaining -eq $r2) 'failed reservation leaves inventory unchanged'
  $failedUpdate=Api PUT "/orders/$id" $admin @{resourceId='4207-R2';quantity=4233}
  Assert ($failedUpdate.StatusCode -eq 409) 'failed gRPC update rejected'
  Assert ((InvRead '/inventory/4207-R1' $user).remaining -eq 2) 'failed update restores old inventory'
  Assert ((InvRead '/inventory/4207-R2' $user).remaining -eq $r2) 'failed update leaves target inventory unchanged'
  Assert ((Api GET "/orders/$id" $user).Content.Contains('4225')) 'failed update leaves order unchanged'
  Assert ((Api PUT "/orders/$id" $admin @{resourceId='4207-R2';quantity=4233}).StatusCode -eq 409) 'duplicate gRPC release rejected'
  Assert ((Api GET "/orders/$id" $user).StatusCode -eq 200) 'REST read by ID'
  Assert ((Api PUT "/orders/$id" $user @{resourceId='4207-R1';quantity=3}).StatusCode -eq 403) 'non-admin PUT forbidden'
  Assert ((Api DELETE "/orders/$id" $user).StatusCode -eq 403) 'non-admin DELETE forbidden'
  Assert ((Api PUT "/orders/$id" $admin @{resourceId='4207-R1';quantity=3}).StatusCode -eq 200) 'admin update'
  Assert ((Api DELETE "/orders/$id" $admin).StatusCode -eq 204) 'admin cancellation'
  $soap='<soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/"><soap:Body><Availability><resourceId>4207-R1</resourceId></Availability></soap:Body></soap:Envelope>'
  $wsdl=Invoke-WebRequest http://localhost:5100/soap?wsdl
  [xml]$wsdlXml=$wsdl.Content
  Assert ($wsdlXml.definitions.service.port.binding -eq 'tns:InventorySoapBinding') 'WSDL parses and binds SOAP service'
  Assert ($wsdlXml.definitions.service.port.address.location.StartsWith('http://localhost:5100/soap')) 'WSDL advertises absolute SOAP endpoint'
  Assert ($wsdl.Content.Contains('InventorySoapBinding')) 'WSDL is exposed'
  $ok=Invoke-WebRequest -Method Post -Uri http://localhost:5100/soap -ContentType 'text/xml' -Body $soap -SkipHttpErrorCheck
  Assert ($ok.StatusCode -eq 200 -and $ok.Content.Contains('<tns:AvailabilityResponse') -and $ok.Content.Contains('<remaining>4227</remaining>')) 'SOAP success uses gRPC'
  $openapi=Invoke-RestMethod http://localhost:5100/openapi.json
  Assert ($openapi.openapi -eq '3.0.3' -and $openapi.paths.PSObject.Properties['/orders/{id}'].Value.delete) 'OpenAPI document parses and documents CRUD'
  $bad=Invoke-WebRequest -Method Post -Uri http://localhost:5100/soap -ContentType 'text/xml' -Body $soap.Replace('4207-R1','bad') -SkipHttpErrorCheck
  Assert ($bad.StatusCode -eq 400 -and $bad.Content.Contains('<soap:Envelope') -and $bad.Content.Contains('<soap:Body><soap:Fault>')) 'SOAP invalid-resource fault'
  $ws=[Net.WebSockets.ClientWebSocket]::new()
  $ws.Options.SetRequestHeader('Authorization',"Bearer $user")
  $ws.ConnectAsync([Uri]'ws://localhost:5100/ws',[Threading.CancellationToken]::None).GetAwaiter().GetResult()|Out-Null
  $bytes=[Text.Encoding]::UTF8.GetBytes('{"resourceId":"4207-R3"}')
  $ws.SendAsync([ArraySegment[byte]]::new($bytes),[Net.WebSockets.WebSocketMessageType]::Text,$true,[Threading.CancellationToken]::None).GetAwaiter().GetResult()|Out-Null
  $buf=[byte[]]::new(2048)
  $n=$ws.ReceiveAsync([ArraySegment[byte]]::new($buf),[Threading.CancellationToken]::None).GetAwaiter().GetResult().Count
  Assert ([Text.Encoding]::UTF8.GetString($buf,0,$n).Contains('subscribed')) 'WebSocket subscription acknowledged'
  $order3=Api POST '/orders' $user @{resourceId='4207-R3';quantity=4}
  $n=$ws.ReceiveAsync([ArraySegment[byte]]::new($buf),[Threading.CancellationToken]::None).GetAwaiter().GetResult().Count
  Assert ([Text.Encoding]::UTF8.GetString($buf,0,$n).Contains('created')) 'WebSocket create notification'
  $id3=($order3.Content|ConvertFrom-Json).id
  Assert ((Api PUT "/orders/$id3" $admin @{resourceId='4207-R3';quantity=2}).StatusCode -eq 200) 'admin update'
  $n=$ws.ReceiveAsync([ArraySegment[byte]]::new($buf),[Threading.CancellationToken]::None).GetAwaiter().GetResult().Count
  Assert ([Text.Encoding]::UTF8.GetString($buf,0,$n).Contains('updated')) 'WebSocket update notification'
  Assert ((Api DELETE "/orders/$id3" $admin).StatusCode -eq 204) 'admin cancellation'
  $n=$ws.ReceiveAsync([ArraySegment[byte]]::new($buf),[Threading.CancellationToken]::None).GetAwaiter().GetResult().Count
  Assert ([Text.Encoding]::UTF8.GetString($buf,0,$n).Contains('cancelled')) 'WebSocket cancellation notification'
  $ws.Dispose()
  Assert ((InvRead '/inventory/4207-R3' $user).remaining -eq 4237) 'inventory restored after cancellation'
  Write-Host 'All integration checks passed.'
} finally {
  if($order){Stop-Process -Id $order.Id -Force -ErrorAction SilentlyContinue}
  if($inventory){Stop-Process -Id $inventory.Id -Force -ErrorAction SilentlyContinue}
}




