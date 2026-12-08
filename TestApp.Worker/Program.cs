using Azure.Identity;
using Azure.Messaging.ServiceBus;
using TestApp.Worker;

// Host, not WebApplication: this is a console app. No Kestrel, no ports, no ingress.
var builder = Host.CreateApplicationBuilder(args);

// Required: a worker without its queue has nothing to do. Two ways to reach it.
// In Azure: the namespace name plus the app's managed identity, so no key exists.
// Locally: the emulator's connection string (the emulator has no Entra ID).
var fullyQualifiedNamespace = builder.Configuration["ServiceBus:FullyQualifiedNamespace"];
var connectionString = builder.Configuration["ServiceBus:ConnectionString"];

var client =
    !string.IsNullOrWhiteSpace(fullyQualifiedNamespace)
        // DefaultAzureCredential finds the user-assigned identity named by
        // AZURE_CLIENT_ID in Container Apps, and your az login locally.
        ? new ServiceBusClient(fullyQualifiedNamespace, new DefaultAzureCredential())
    : !string.IsNullOrWhiteSpace(connectionString)
        ? new ServiceBusClient(connectionString)
    : throw new InvalidOperationException(
        "Service Bus is not configured. In Azure set ServiceBus__FullyQualifiedNamespace " +
        "(e.g. testapp-sb-9633.servicebus.windows.net) and AZURE_CLIENT_ID; locally " +
        "TestApp.AppHost supplies ServiceBus__ConnectionString for the emulator.");

builder.Services.AddSingleton(client);
builder.Services.AddHostedService<ReportWorker>();

builder.Build().Run();
