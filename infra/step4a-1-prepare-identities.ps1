# Step 4a, phase 1 of 3: give the apps identities and permissions.
#
# Changes nothing the apps currently use: they keep running on their secrets.
# Safe to run twice; every command either creates or finds what exists.
# Run from a terminal where `az login --tenant <tenant>` has succeeded.
#
# Creates (all free):
#   - user-assigned managed identities id-testapp-api and id-testapp-worker
#   - attaches each to its container app
#   - Service Bus roles on the reports queue:
#       api    -> Azure Service Bus Data Sender
#       worker -> Azure Service Bus Data Receiver (process messages)
#       worker -> Azure Service Bus Data Owner (the autoscaler reads the queue's
#                 message count, a management operation that needs Owner)
#   - you as Microsoft Entra admin of the SQL server, so you can create the
#     database user for the API identity (phase 1b, SQL below)

$ErrorActionPreference = 'Stop'
$rg = 'testapp-rg'
$location = 'northeurope'
$sbNamespace = 'testapp-sb-9633'
$sqlServer = 'testapp-sql-pc59f'

function Invoke-Az {
    # az writes warnings to stderr, and Windows PowerShell 5.1 turns any stderr
    # line from a native command into a terminating error under 'Stop', even
    # with 2>$null. Relax it for this call and judge success by the exit code.
    $ErrorActionPreference = 'Continue'
    $output = & az @args 2>$null
    if ($LASTEXITCODE -ne 0) { throw "az $($args -join ' ') failed with exit code $LASTEXITCODE" }
    $output
}

Write-Host '1. Managed identities'
$identities = @{}
foreach ($name in 'id-testapp-api', 'id-testapp-worker') {
    $identities[$name] = Invoke-Az identity create -g $rg -n $name -l $location -o json | ConvertFrom-Json
    Write-Host "   $name  clientId=$($identities[$name].clientId)"
}
$api = $identities['id-testapp-api']
$worker = $identities['id-testapp-worker']

Write-Host '2. Attach identities to the container apps'
Invoke-Az containerapp identity assign -g $rg -n testapp --user-assigned $api.id -o none
Invoke-Az containerapp identity assign -g $rg -n testapp-worker --user-assigned $worker.id -o none

Write-Host '3. Service Bus roles, scoped to the reports queue only'
$queueId = Invoke-Az servicebus queue show -g $rg --namespace-name $sbNamespace -n reports --query id -o tsv
# A new identity can take a minute to appear everywhere in Entra ID; passing
# --assignee-principal-type skips the lookup that would otherwise fail.
$grants = @(
    @{ who = $api.principalId;    role = 'Azure Service Bus Data Sender' },
    @{ who = $worker.principalId; role = 'Azure Service Bus Data Receiver' },
    @{ who = $worker.principalId; role = 'Azure Service Bus Data Owner' }
)
foreach ($g in $grants) {
    # No JMESPath functions here: az is az.cmd, and cmd.exe mangles the
    # parentheses in a query like length(@). Count in PowerShell instead.
    $existing = @(Invoke-Az role assignment list --assignee $g.who --role $g.role --scope $queueId --query '[].id' -o tsv)
    if ($existing.Count -eq 0) {
        Invoke-Az role assignment create --assignee-object-id $g.who --assignee-principal-type ServicePrincipal --role $g.role --scope $queueId -o none
    }
    Write-Host "   $($g.role)"
}

Write-Host '4. You as Microsoft Entra admin of the SQL server'
$me = Invoke-Az ad signed-in-user show -o json | ConvertFrom-Json
Invoke-Az sql server ad-admin create -g $rg -s $sqlServer --display-name $me.userPrincipalName --object-id $me.id -o none
Write-Host "   $($me.userPrincipalName)"

Write-Host ''
Write-Host 'Done. Next (phase 1b): create the API''s database user. Run this in clinicdb'
Write-Host 'as the Entra admin (Azure portal > clinicdb > Query editor > Microsoft Entra authentication):'
Write-Host ''
Write-Host "  CREATE USER [id-testapp-api] FROM EXTERNAL PROVIDER;"
Write-Host "  ALTER ROLE db_datareader ADD MEMBER [id-testapp-api];"
Write-Host "  ALTER ROLE db_datawriter ADD MEMBER [id-testapp-api];"
Write-Host "  ALTER ROLE db_ddladmin  ADD MEMBER [id-testapp-api];   -- migrations on startup"
Write-Host ''
Write-Host "API identity clientId (needed for phase 2): $($api.clientId)"
Write-Host "Worker identity clientId (needed for phase 2): $($worker.clientId)"
