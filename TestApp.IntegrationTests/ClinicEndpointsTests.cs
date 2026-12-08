using System.Net;
using System.Net.Http.Json;

namespace TestApp.IntegrationTests;

/// <summary>
/// Calls the clinic endpoints over HTTP, exactly as the Angular app does, and
/// checks the answers against the example rows from the InitialClinics migration.
/// </summary>
public sealed class ClinicEndpointsTests(ApiFixture api)
{
    // The JSON shapes the frontend relies on, written out here on purpose instead
    // of reusing the API's records. If someone renames a property in the API, the
    // API still compiles, but this test fails: that is the contract breaking.
    private sealed record Clinic(int Id, string Name, string City, string Address, int DoctorCount);

    private sealed record Doctor(int Id, string Name, string Specialty);

    private readonly HttpClient _client = api.CreateClient();

    private static CancellationToken Ct => TestContext.Current.CancellationToken;

    [Fact]
    public async Task Clinics_are_listed_by_city_with_their_doctor_counts()
    {
        var clinics = await _client.GetFromJsonAsync<List<Clinic>>("/clinics", Ct);

        Assert.NotNull(clinics);
        Assert.Equal(
            [
                ("Bucharest", "Aurora Medical Center", 3),
                ("Cluj-Napoca", "Someș Health Clinic", 2),
                ("Iași", "Copou Family Clinic", 2),
                ("Timișoara", "Bega Medical", 2),
            ],
            clinics.Select(c => (c.City, c.Name, c.DoctorCount)));
    }

    [Fact]
    public async Task Romanian_diacritics_survive_the_round_trip_through_SQL()
    {
        // nvarchar stores Unicode. Had a column been varchar, "ș" would come back
        // as "?", and only a test against a real database would notice.
        var doctors = await _client.GetFromJsonAsync<List<Doctor>>("/clinics/2/doctors", Ct);

        Assert.Contains(doctors!, d => d.Name == "Dr. Ioana Mureșan");
    }

    [Fact]
    public async Task A_clinics_doctors_are_listed_by_name()
    {
        var doctors = await _client.GetFromJsonAsync<List<Doctor>>("/clinics/1/doctors", Ct);

        Assert.Equal(
            ["Dr. Ana Ionescu", "Dr. Elena Dobre", "Dr. Mihai Stan"],
            doctors!.Select(d => d.Name));
    }

    [Fact]
    public async Task An_unknown_clinic_is_404_not_an_empty_list()
    {
        var response = await _client.GetAsync("/clinics/99/doctors", Ct);

        Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
    }

    [Fact]
    public async Task Every_response_says_which_replica_served_it()
    {
        var response = await _client.GetAsync("/clinics", Ct);

        Assert.True(response.Headers.Contains("X-Served-By"));
    }
}
