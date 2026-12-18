namespace PazyfaGameNet.Service;

public sealed class GameNetOptions
{
    public int SampleIntervalSeconds { get; set; } = 5;
    public string[] ProbeHosts { get; set; } = ["1.1.1.1", "8.8.8.8"];
    public string[] GameProcessNames { get; set; } = ["DayZ", "DayZ_x64"];
}