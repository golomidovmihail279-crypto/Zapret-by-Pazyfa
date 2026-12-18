using PazyfaGameNet.Service;

var builder = Host.CreateApplicationBuilder(args);
builder.Services.AddWindowsService(options =>
{
    options.ServiceName = "Pazyfa GameNet";
});
builder.Services.Configure<GameNetOptions>(builder.Configuration.GetSection("GameNet"));
builder.Services.AddHostedService<GameNetWorker>();
await builder.Build().RunAsync();