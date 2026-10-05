$nodePath = 'C:\Users\praka\.cache\codex-runtimes\codex-primary-runtime\dependencies\node\bin\node.exe'
if (-not (Test-Path -LiteralPath $nodePath)) { $nodePath = (Get-Command node -ErrorAction SilentlyContinue).Source }
if (-not $nodePath) { Write-Error 'Node.js is needed to start this local app.'; exit 1 }
$serverPath = Join-Path $PSScriptRoot 'server.mjs'
Start-Process -FilePath $nodePath -ArgumentList @($serverPath) -WorkingDirectory $PSScriptRoot -WindowStyle Hidden
Start-Sleep -Milliseconds 500
Write-Output 'LittleSteps is ready at http://127.0.0.1:4173'
