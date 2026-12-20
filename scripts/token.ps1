param([ValidateSet('user','admin')][string]$Role='user')
if(-not $env:JWT_SECRET){ throw 'Set JWT_SECRET first.' }
function Enc($x){ [Convert]::ToBase64String($x).TrimEnd('=').Replace('+','-').Replace('/','_') }
$head=Enc([Text.Encoding]::UTF8.GetBytes('{"alg":"HS256","typ":"JWT"}'))
$now=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$body=Enc([Text.Encoding]::UTF8.GetBytes((@{iss='SCM-4207';aud='SCM-4207';role=$Role;iat=$now;exp=($now+3600)} | ConvertTo-Json -Compress)))
$msg="$head.$body"
$mac=[Security.Cryptography.HMACSHA256]::new([Text.Encoding]::UTF8.GetBytes($env:JWT_SECRET))
"$msg.$(Enc($mac.ComputeHash([Text.Encoding]::ASCII.GetBytes($msg))))"
