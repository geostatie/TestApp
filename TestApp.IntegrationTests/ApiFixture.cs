using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.DependencyInjection;
using Testcontainers.MsSql;
using TestApp.Data;

// One SQL Server container and one API for the whole test run. Starting SQL
// Server takes several seconds, so sharing it is what keeps the suite fast.
// Every test here only reads, so sharing the database is safe.
[assembly: AssemblyFixture(typeof(TestApp.IntegrationTests.ApiFixture))]

namespace TestApp.IntegrationTests;

/// <summary>
/// Starts a real SQL Server in Docker, then the real API in memory against it.
/// The API's own startup code runs unchanged, including MigrateAsync, so the
/// tests also prove the migrations apply to an empty database.
/// </summary>
public sealed class ApiFixture : IAsyncLifetime
{
    // The same engine as Azure SQL and the AppHost's SQL Server container.
    private readonly MsSqlContainer _sql =
        new MsSqlBuilder("mcr.microsoft.com/mssql/server:2022-latest").Build();

    private WebApplicationFactory<Program>? _factory;

    public WebApplicationFactory<Program> Factory =>
        _factory ?? throw new InvalidOperationException("The fixture has not started yet.");

    public async ValueTask InitializeAsync()
    {
        await _sql.StartAsync();

        // Testcontainers' connection string points at the master database. The
        // API should own its database the way it does in Azure, so name one;
        // MigrateAsync creates it when it does not exist.
        var connectionString = _sql.GetConnectionString()
            .Replace("Database=master", "Database=clinicdb", StringComparison.OrdinalIgnoreCase);

        _factory = new WebApplicationFactory<Program>().WithWebHostBuilder(host => host
            // Not "Development": that would load the developer's user secrets,
            // and a test must not depend on what is configured on one machine.
            .UseEnvironment("Testing")
            // UseSetting is applied before Program.cs reads its configuration,
            // so the required ConnectionStrings:clinicdb is there in time.
            .UseSetting("ConnectionStrings:clinicdb", connectionString)
            // No Service Bus: the API must still start, without POST /reports.
            .UseSetting("ServiceBus:ConnectionString", ""));

        // Creating the server runs Program.cs, migrations included. Doing it here
        // means a broken startup fails once, clearly, instead of in every test.
        _ = _factory.Server;
    }

    public HttpClient CreateClient() => Factory.CreateClient();

    /// <summary>A ClinicDb from the API's own container, for checks below the HTTP layer.</summary>
    public AsyncServiceScope CreateScope(out ClinicDb db)
    {
        var scope = Factory.Services.CreateAsyncScope();
        db = scope.ServiceProvider.GetRequiredService<ClinicDb>();
        return scope;
    }

    public async ValueTask DisposeAsync()
    {
        if (_factory is not null)
        {
            await _factory.DisposeAsync();
        }

        await _sql.DisposeAsync();
    }
}
