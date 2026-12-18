using System.Diagnostics;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text.Json;
using Microsoft.Extensions.Options;

namespace PazyfaGameNet.Service;

public sealed class GameNetWorker(
    ILogger<GameNetWorker> logger,
    IOptions<GameNetOptions> options) : BackgroundService
{
    private readonly GameNetOptions _options = options.Value;
    private readonly string _logPath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
        "Pazyfa", "GameNet", "telemetry.jsonl");

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(_logPath)!);
        logger.LogInformation("Pazyfa GameNet telemetry service started.");

        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                var sample = await CollectSampleAsync(stoppingToken);
                var json = JsonSerializer.Serialize(sample);
                await File.AppendAllTextAsync(_logPath, json + Environment.NewLine, stoppingToken);
                logger.LogInformation(
                    "Network sample: {AdapterCount} adapters, {GameConnectionCount} game TCP connections.",
                    sample.Adapters.Count, sample.GameConnections.Count);
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                logger.LogError(ex, "Telemetry sample failed.");
            }

            await Task.Delay(TimeSpan.FromSeconds(
                Math.Clamp(_options.SampleIntervalSeconds, 2, 60)), stoppingToken);
        }
    }

    private async Task<NetworkSample> CollectSampleAsync(CancellationToken token)
    {
        var adapters = NetworkInterface.GetAllNetworkInterfaces()
            .Where(n => n.OperationalStatus == OperationalStatus.Up)
            .Select(n =>
            {
                var stats = n.GetIPStatistics();
                return new AdapterSample(
                    n.Name, n.NetworkInterfaceType.ToString(),
                    stats.BytesReceived, stats.BytesSent,
                    stats.UnicastPacketsReceived, stats.UnicastPacketsSent,
                    stats.IncomingPacketsDiscarded, stats.OutgoingPacketsDiscarded);
            }).ToList();

        var probes = new List<ProbeSample>();
        using var ping = new Ping();
        foreach (var host in _options.ProbeHosts.Take(4))
        {
            try
            {
                var reply = await ping.SendPingAsync(host, 1500);
                probes.Add(new ProbeSample(host, reply.Status.ToString(),
                    reply.Status == IPStatus.Success ? reply.RoundtripTime : null));
            }
            catch (Exception ex) when (ex is PingException or SocketException)
            {
                probes.Add(new ProbeSample(host, "Error", null));
            }
        }

        var wanted = new HashSet<string>(
            _options.GameProcessNames.Select(x => x.Trim().ToLowerInvariant()),
            StringComparer.OrdinalIgnoreCase);
        var gameConnections = ReadTcpConnections()
            .Where(c => c.ProcessName is not null &&
                        wanted.Contains(Path.GetFileNameWithoutExtension(c.ProcessName).ToLowerInvariant()))
            .ToList();

        return new NetworkSample(DateTimeOffset.UtcNow, adapters, probes, gameConnections);
    }

    private static List<GameConnectionSample> ReadTcpConnections()
    {
        var processNames = Process.GetProcesses()
            .Select(p =>
            {
                try { return (p.Id, p.ProcessName); }
                catch { return (p.Id, (string?)null); }
                finally { p.Dispose(); }
            })
            .Where(x => x.Item2 is not null)
            .ToDictionary(x => x.Id, x => x.Item2!);

        var result = new List<GameConnectionSample>();
        try
        {
            foreach (var line in RunNetstat())
            {
                var parts = line.Split(' ', StringSplitOptions.RemoveEmptyEntries);
                if (parts.Length < 5 || !int.TryParse(parts[^1], out var pid)) continue;
                if (!processNames.TryGetValue(pid, out var name)) continue;
                result.Add(new GameConnectionSample(name, parts[1], parts[2], parts[3]));
            }
        }
        catch { /* Telemetry must never stop the service. */ }
        return result;
    }

    private static IEnumerable<string> RunNetstat()
    {
        using var process = new Process
        {
            StartInfo = new ProcessStartInfo("netstat.exe", "-ano -p tcp")
            {
                UseShellExecute = false,
                RedirectStandardOutput = true,
                CreateNoWindow = true
            }
        };
        process.Start();
        var output = process.StandardOutput.ReadToEnd();
        process.WaitForExit(3000);
        return output.Split(Environment.NewLine, StringSplitOptions.RemoveEmptyEntries)
            .Where(line => line.Contains("TCP", StringComparison.OrdinalIgnoreCase));
    }
}

public sealed record NetworkSample(
    DateTimeOffset TimestampUtc,
    List<AdapterSample> Adapters,
    List<ProbeSample> Probes,
    List<GameConnectionSample> GameConnections);

public sealed record AdapterSample(
    string Name, string Type, long BytesReceived, long BytesSent,
    long PacketsReceived, long PacketsSent,
    long IncomingDiscards, long OutgoingDiscards);

public sealed record ProbeSample(string Host, string Status, long? RoundtripMs);

public sealed record GameConnectionSample(
    string ProcessName, string LocalEndpoint, string RemoteEndpoint, string State);