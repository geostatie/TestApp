using System.Net;
using System.Net.Http.Json;
using Microsoft.EntityFrameworkCore;

namespace TestApp.IntegrationTests;

/// <summary>
/// Checks what happens below and around the endpoints: the schema and the
/// optional Service Bus dependency.
/// </summary>
public sealed class StartupTests(ApiFixture api)
{
    private static CancellationToken Ct => TestContext.Current.CancellationToken;

    [Fact]
    public async Task Startup_applied_every_migration()
    {
        await using var scope = api.CreateScope(out var db);

        Assert.Empty(await db.Database.GetPendingMigrationsAsync(Ct));
        Assert.Contains("20261112155019_InitialClinics", await db.Database.GetAppliedMigrationsAsync(Ct));
    }

    // No test here for "an entity changed but nobody ran dotnet ef migrations add":
    // since EF Core 9, MigrateAsync refuses to run in that state and throws
    // PendingModelChangesWarning. The API would crash on startup in Azure; here
    // the fixture fails instead, so every test fails with that message, before
    // anything is deployed.

    [Fact]
    public async Task Without_Service_Bus_the_API_runs_but_does_not_offer_reports()
    {
        // The fixture gives the API no Service Bus connection string. The API
        // must still serve clinics, and simply not map the queueing endpoint.
        var client = api.CreateClient();

        var response = await client.PostAsJsonAsync("/reports", new { subject = "test" }, Ct);

        Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
    }
}
