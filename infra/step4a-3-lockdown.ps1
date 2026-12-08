# Step 4a, phase 3 of 3: remove the secrets and switch off key and password sign-in.
#
# Run only after phase 2 is verified (GET /clinics and POST /reports work on the
# new revisions). This is the one-way part: the deleted secrets and SAS keys
# cannot be brought back. Undoing it means switching local auth back on
# (Service Bus) or turning off Entra-only (SQL), then making new keys and
# secrets by hand. step4a-2-rollback.ps1 no longer works after this.
#
# What it deletes or changes:
#   - testapp:        env ServiceBus__ConnectionString; secrets sb-send, sql-clinicdb
#   - testapp-worker: env ServiceBus__ConnectionString; secrets sb-listen, sb-manage
#   - queue "reports": SAS rules api-send, worker-listen, keda-manage
#   - Service Bus namespace: disableLocalAuth = true (every SAS key stops working,
#     RootManageSharedAccessKey included; the rule itself is left in place)
#   - SQL server: Entra-only authentication (the SQL admin password stops working)
#
# Safe to run again: each step skips what is already done.

$ErrorActionPreference = 'Stop'
$rg = 'testapp-rg'
$sbNamespace = 'testapp-sb-9633'
$sqlServer = 'testapp-sql-pc59f'

function Invoke-Az {
    # See step4a-1: stderr warnings must not abort the script under 'Stop'.
    $ErrorActionPreference = 'Continue'
    $output = & az @args 2>$null
    if ($LASTEXITCODE -ne 0) { throw "az $($args -join ' ') failed with exit code $LASTEXITCODE" }
    $output
}

function Get-App($name) {
    Invoke-Az containerapp show -g $rg -n $name -o json | ConvertFrom-Json
}

function Get-EnvVar($app, $name) {
    $app.properties.template.containers[0].env | Where-Object { $_.name -eq $name }
}

Write-Host '0. Checking that phase 2 is in place (stops here if not)'
$apiApp = Get-App 'testapp'
$workerApp = Get-App 'testapp-worker'
$problems = @()
foreach ($pair in @(@('testapp', $apiApp), @('testapp-worker', $workerApp))) {
    $name, $app = $pair
    if (-not (Get-EnvVar $app 'AZURE_CLIENT_ID')) { $problems += "$name has no AZURE_CLIENT_ID" }
    if (-not (Get-EnvVar $app 'ServiceBus__FullyQualifiedNamespace')) { $problems += "$name has no ServiceBus__FullyQualifiedNamespace" }
    if ($app.properties.runningStatus -ne 'Running') { $problems += "$name is $($app.properties.runningStatus)" }
}
$sql = Get-EnvVar $apiApp 'ConnectionStrings__clinicdb'
if (-not $sql -or $sql.secretRef -or $sql.value -notmatch 'Active Directory Default') {
    $problems += 'testapp still reads SQL through a secret or password'
}
$rule = $workerApp.properties.template.scale.rules | Where-Object { $_.name -eq 'sb-queue' }
if (-not $rule -or -not $rule.custom.identity -or $rule.custom.auth.Count -gt 0) {
    $problems += 'the worker scale rule sb-queue does not use the identity only'
}
if ($problems) { throw "Phase 2 is not complete, nothing was changed:`n - $($problems -join "`n - ")" }
Write-Host '   ok'

Write-Host '1. Apps: drop the connection-string variables, then the secrets'
$plan = @{
    'testapp'        = @{ App = $apiApp;    Secrets = @('sb-send', 'sql-clinicdb') }
    'testapp-worker' = @{ App = $workerApp; Secrets = @('sb-listen', 'sb-manage') }
}
foreach ($name in 'testapp', 'testapp-worker') {
    $app = $plan[$name].App
    # A secret cannot be removed while a variable still points at it.
    if (Get-EnvVar $app 'ServiceBus__ConnectionString') {
        Invoke-Az containerapp update -g $rg -n $name -o none --remove-env-vars ServiceBus__ConnectionString
        Write-Host "   $name : removed ServiceBus__ConnectionString"
    }
    $present = @(Invoke-Az containerapp secret list -g $rg -n $name --query '[].name' -o tsv)
    $toRemove = @($plan[$name].Secrets | Where-Object { $present -contains $_ })
    if ($toRemove.Count -gt 0) {
        Invoke-Az containerapp secret remove -g $rg -n $name -o none --secret-names @toRemove
        Write-Host "   $name : removed secrets $($toRemove -join ', ')"
    }
}

Write-Host '2. Queue: delete the SAS rules'
$rules = @(Invoke-Az servicebus queue authorization-rule list -g $rg --namespace-name $sbNamespace --queue-name reports --query '[].name' -o tsv)
foreach ($r in 'api-send', 'worker-listen', 'keda-manage') {
    if ($rules -contains $r) {
        Invoke-Az servicebus queue authorization-rule delete -g $rg --namespace-name $sbNamespace --queue-name reports -n $r -o none
        Write-Host "   deleted $r"
    }
}

Write-Host '3. Service Bus: switch off key (SAS) sign-in'
Invoke-Az servicebus namespace update -g $rg -n $sbNamespace --disable-local-auth true -o none

Write-Host '4. SQL: Entra sign-in only'
Invoke-Az sql server ad-only-auth enable -g $rg -n $sqlServer -o none

Write-Host '5. Result'
foreach ($name in 'testapp', 'testapp-worker') {
    $secrets = @(Invoke-Az containerapp secret list -g $rg -n $name --query '[].name' -o tsv)
    $state = Invoke-Az containerapp show -g $rg -n $name --query '[properties.latestRevisionName, properties.runningStatus]' -o tsv
    Write-Host "   $name : secrets [$($secrets -join ', ')] $($state -join ' ')"
}
$local = Invoke-Az servicebus namespace show -g $rg -n $sbNamespace --query disableLocalAuth -o tsv
$adOnly = Invoke-Az sql server ad-only-auth get -g $rg -n $sqlServer --query azureAdOnlyAuthentication -o tsv
Write-Host "   Service Bus disableLocalAuth=$local, SQL Entra-only=$adOnly"
Write-Host 'Done. Verify: GET /clinics, POST /reports, the worker log.'
