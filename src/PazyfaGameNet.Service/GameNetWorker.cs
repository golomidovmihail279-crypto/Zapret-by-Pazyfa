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
    private readonly Dictionary<string, (long Received, long Sent, DateTimeOffset At)> _previousAdapterCounters =
        new(StringComparer.OrdinalIgnoreCase);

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
                    "Network sample: {AdapterCount} adapters, {GameTcpConnectionCount} game TCP connections, {GameUdpEndpointCount} game UDP endpoints.",
                    sample.Adapters.Count, sample.GameConnections.Count, sample.GameUdpEndpoints.Count);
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
        var sampledAt = DateTimeOffset.UtcNow;
        var adapters = new List<AdapterSample>();
        foreach (var network in NetworkInterface.GetAllNetworkInterfaces()
                     .Where(n => n.OperationalStatus == OperationalStatus.Up))
        {
            var stats = network.GetIPStatistics();
            var received = stats.BytesReceived;
            var sent = stats.BytesSent;
            double? receiveRate = null;
            double? sendRate = null;

            if (_previousAdapterCounters.TryGetValue(network.Id, out var previous))
            {
                var elapsed = (sampledAt - previous.At).TotalSeconds;
                if (elapsed > 0 && received >= previous.Received && sent >= previous.Sent)
                {
                    receiveRate = (received - previous.Received) / elapsed;
                    sendRate = (sent - previous.Sent) / elapsed;
                }
            }

            _previousAdapterCounters[network.Id] = (received, sent, sampledAt);
            var linkSpeed = network.Speed > 0 ? network.Speed : 0;
            double? receiveUtilization = linkSpeed > 0 && receiveRate.HasValue
                ? Math.Round(receiveRate.Value * 8d / linkSpeed * 100d, 2)
                : null;
            double? sendUtilization = linkSpeed > 0 && sendRate.HasValue
                ? Math.Round(sendRate.Value * 8d / linkSpeed * 100d, 2)
                : null;

            adapters.Add(new AdapterSample(
                network.Name, network.NetworkInterfaceType.ToString(),
                received, sent, receiveRate, sendRate, linkSpeed,
                receiveUtilization, sendUtilization,
                stats.UnicastPacketsReceived, stats.UnicastPacketsSent,
                stats.IncomingPacketsDiscarded, stats.OutgoingPacketsDiscarded));
        }

        var probes = new List<ProbeSample>();
        foreach (var host in _options.ProbeHosts.Take(4))
        {
            var times = new List<long>();
            var failed = 0;
            using var ping = new Ping();
            for (var i = 0; i < 5; i++)
            {
                try
                {
                    var reply = await ping.SendPingAsync(host, 1000);
                    if (reply.Status == IPStatus.Success)
                        times.Add(reply.RoundtripTime);
                    else
                        failed++;
                }
                catch (Exception ex) when (ex is PingException or SocketException)
                {
                    failed++;
                }
            }

            var jitter = times.Count > 1
                ? times.Zip(times.Skip(1), (a, b) => Math.Abs(b - a)).Average()
                : (double?)null;
            probes.Add(new ProbeSample(
                host,
                times.Count == 0 ? "NoReply" : failed == 0 ? "Success" : "PartialLoss",
                times.Count == 0 ? null : (long)Math.Round(times.Average()),
                times.Count == 0 ? null : times.Min(),
                times.Count == 0 ? null : times.Max(),
                Math.Round(failed / 5d * 100d, 1),
                jitter is null ? null : Math.Round(jitter.Value, 1)));
        }

        var wanted = new HashSet<string>(
            _options.GameProcessNames.Select(x => x.Trim().ToLowerInvariant()),
            StringComparer.OrdinalIgnoreCase);
        var gameConnections = ReadTcpConnections()
            .Where(c => wanted.Contains(c.ProcessName.ToLowerInvariant()))
            .ToList();
        var gameUdpEndpoints = ReadUdpEndpoints()
            .Where(c => wanted.Contains(c.ProcessName.ToLowerInvariant()))
            .ToList();

        return new NetworkSample(sampledAt, adapters, probes,
            gameConnections, gameUdpEndpoints);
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

 
    private static List<GameUdpEndpointSample> ReadUdpEndpoints()
    {
        var processNames = Process.GetProcesses()
            .Select(p =>
            {
                try { return (p.Id, p.ProcessName); }
                catch { return (p.Id, (string?)null); }
                finally { p.Dispose(); }
            })
            .Where(x => x.Item2 is not null)
            .GroupBy(x => x.Id)
            .ToDictionary(x => x.Key, x => x.First().Item2!);

        var result = new List<GameUdpEndpointSample>();
        try
        {
            foreach (var line in RunNetstat("-ano -p udp", "UDP"))
            {
                var parts = line.Split(' ', StringSplitOptions.RemoveEmptyEntries);
                if (parts.Length < 4 || !int.TryParse(parts[^1], out var pid)) continue;
                if (!processNames.TryGetValue(pid, out var name)) continue;
                result.Add(new GameUdpEndpointSample(name, parts[1], parts[2], pid));
            }
        }
        catch { /* UDP metadata is best-effort and must never stop telemetry. */ }
        return result;
    }

    private static IEnumerable<string> RunNetstat(string arguments = "-ano -p tcp", string protocol = "TCP")
    {
        using var process = new Process
        {
            StartInfo = new ProcessStartInfo("netstat.exe", arguments)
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
            .Where(line => line.TrimStart().StartsWith(protocol, StringComparison.OrdinalIgnoreCase));
    }
}

public sealed record NetworkSample(
    DateTimeOffset TimestampUtc,
    List<AdapterSample> Adapters,
    List<ProbeSample> Probes,
    List<GameConnectionSample> GameConnections,
    List<GameUdpEndpointSample> GameUdpEndpoints);

public sealed record AdapterSample(
    string Name, string Type, long BytesReceived, long BytesSent,
    double? ReceiveBytesPerSecond, double? SendBytesPerSecond,
    long LinkSpeedBitsPerSecond,
    double? ReceiveUtilizationPercent, double? SendUtilizationPercent,
    long PacketsReceived, long PacketsSent,
    long IncomingDiscards, long OutgoingDiscards);

public sealed record ProbeSample(
    string Host, string Status, long? AverageRoundtripMs,
    long? MinRoundtripMs, long? MaxRoundtripMs,
    double PacketLossPercent, double? ApproximateJitterMs);

public sealed record GameConnectionSample(
    string ProcessName, string LocalEndpoint, string RemoteEndpoint, string State);
public sealed record GameUdpEndpointSample(string ProcessName, string LocalEndpoint, string RemoteEndpoint, int ProcessId);
