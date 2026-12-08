# Undoes step4a-2-switch-to-identities.ps1: back to the secrets, which phase 2
# leaves in place. Stops working once phase 3 has deleted them.

$ErrorActionPreference = 'Stop'
$rg = 'testapp-rg'

function Invoke-Az {
    $ErrorActionPreference = 'Continue'
    $output = & az @args 2>$null
    if ($LASTEXITCODE -ne 0) { throw "az $($args -join ' ') failed with exit code $LASTEXITCODE" }
    $output
}

Invoke-Az containerapp update -g $rg -n testapp -o none `
    --set-env-vars 'ConnectionStrings__clinicdb=secretref:sql-clinicdb' `
    --remove-env-vars AZURE_CLIENT_ID ServiceBus__FullyQualifiedNamespace

Invoke-Az containerapp update -g $rg -n testapp-worker -o none `
    --remove-env-vars AZURE_CLIENT_ID ServiceBus__FullyQualifiedNamespace `
    --scale-rule-name sb-queue --scale-rule-type azure-servicebus `
    --scale-rule-metadata namespace=testapp-sb-9633 queueName=reports messageCount=5 `
    --scale-rule-auth connection=sb-manage

Write-Host 'Rolled back to secrets.'
