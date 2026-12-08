# Step 4a, phase 2 of 3: point the apps at their identities instead of secrets.
#
# Run after PR #4 is merged and deployed (the apps must understand
# ServiceBus__FullyQualifiedNamespace) and after the SQL user for
# id-testapp-api exists in clinicdb.
#
# Nothing is deleted: the secrets stay on the apps, unused. The old Service
# Bus connection-string variables stay too; the code prefers the namespace when
# both are set. So step4a-2-rollback.ps1 undoes this in one run.
# Needs the containerapp CLI extension (az extension add --name containerapp)
# for --scale-rule-identity.

$ErrorActionPreference = 'Stop'
$rg = 'testapp-rg'
$sbHost = 'testapp-sb-9633.servicebus.windows.net'
$sqlHost = 'testapp-sql-pc59f.database.windows.net'

function Invoke-Az {
    # See step4a-1: stderr warnings must not abort the script under 'Stop'.
    $ErrorActionPreference = 'Continue'
    $output = & az @args 2>$null
    if ($LASTEXITCODE -ne 0) { throw "az $($args -join ' ') failed with exit code $LASTEXITCODE" }
    $output
}

$api = Invoke-Az identity show -g $rg -n id-testapp-api -o json | ConvertFrom-Json
$worker = Invoke-Az identity show -g $rg -n id-testapp-worker -o json | ConvertFrom-Json

# Not a secret: it names a server, a database and which identity to use. The
# proof of identity is a token Azure issues to the container, never stored.
$sqlConnection = "Server=tcp:$sqlHost,1433;Database=clinicdb;" +
    "Authentication=Active Directory Default;User Id=$($api.clientId);" +
    "Encrypt=True;Connection Timeout=60"

Write-Host '1. API: SQL and Service Bus through id-testapp-api'
Invoke-Az containerapp update -g $rg -n testapp -o none --set-env-vars `
    "AZURE_CLIENT_ID=$($api.clientId)" `
    "ServiceBus__FullyQualifiedNamespace=$sbHost" `
    "ConnectionStrings__clinicdb=$sqlConnection"

Write-Host '2. Worker: Service Bus and the autoscaler through id-testapp-worker'
# Re-declaring the rule by name replaces it: same metadata, but authenticated
# by the identity instead of the sb-manage secret.
Invoke-Az containerapp update -g $rg -n testapp-worker -o none `
    --set-env-vars "AZURE_CLIENT_ID=$($worker.clientId)" "ServiceBus__FullyQualifiedNamespace=$sbHost" `
    --scale-rule-name sb-queue --scale-rule-type azure-servicebus `
    --scale-rule-metadata namespace=testapp-sb-9633 queueName=reports messageCount=5 `
    --scale-rule-identity $worker.id

Write-Host '3. New revisions'
foreach ($app in 'testapp', 'testapp-worker') {
    $state = Invoke-Az containerapp show -g $rg -n $app --query '[properties.latestRevisionName, properties.latestReadyRevisionName, properties.runningStatus]' -o tsv
    Write-Host "   $app : $($state -join ' ')"
}
Write-Host 'Done. Verify before phase 3: GET /clinics, POST /reports, the worker log.'
