using System;
using System.IO;
using System.Text.Json;

namespace Xingzhe;

internal readonly record struct PowerSample(bool? Plugged, int? Level, bool? Closed)
{
    public bool Known => Plugged.HasValue && Level is >= 0 and <= 100;
    public bool Low(int threshold) => Plugged == false && Known && Level <= threshold;
}

internal sealed class Preferences
{
    static readonly string FilePath = Path.Combine(Storage.Folder, "preferences.json");
    public static readonly int[] Durations = [30, 60, 120, 240, 480, 0];
    public int Minutes { get; set; }
    public bool Display { get; set; }
    public bool Lid { get; set; }
    public int Threshold { get; set; } = 20;
    public bool Protect { get; set; } = true;
    public bool TooltipTime { get; set; } = true;

    public static Preferences Load()
    {
        try
        {
            var p = JsonSerializer.Deserialize<Preferences>(File.ReadAllText(FilePath)) ?? new();
            if (Array.IndexOf(Durations, p.Minutes) < 0) p.Minutes = 0;
            p.Threshold = Math.Clamp(p.Threshold, 1, 100);
            return p;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException) { return new(); }
    }
    public void Save() => Storage.Save(FilePath, this);
}

internal sealed class AwakeController(Preferences options, LidOverride lid,
    Action<bool> request, Action release, Func<PowerSample> read, Func<DateTimeOffset> clock)
{
    public bool Active { get; private set; }
    public bool LidActive => Active && lid.IsHeld;
    public DateTimeOffset Started { get; private set; }
    public DateTimeOffset? End { get; private set; }
    public TimeSpan? Remaining => End is { } end ? TimeSpan.FromTicks(Math.Max(0, (end - clock()).Ticks)) : null;
    public TimeSpan Elapsed => clock() - Started;
    public double Fraction => Remaining is { } left && options.Minutes > 0
        ? Math.Clamp(left.TotalMinutes / options.Minutes, 0, 1) : 1;
    public string Message { get; set; } = "";
    public bool RecoveryNeeded { get; private set; }
    public bool LidFailed { get; private set; }

    public static string Countdown(TimeSpan value)
    {
        int n = Math.Max(0, (int)Math.Ceiling(value.TotalSeconds));
        return n >= 3600 ? $"{n / 3600}:{n / 60 % 60:00}:{n % 60:00}" : $"{n / 60}:{n % 60:00}";
    }

    public void ChangeTime(int minutes)
    {
        if (Array.IndexOf(Preferences.Durations, minutes) < 0) throw new ArgumentOutOfRangeException(nameof(minutes));
        options.Minutes = minutes;
        if (Active) End = minutes == 0 ? null : clock().AddMinutes(minutes);
    }

    public void Recover(bool previous = false)
    {
        try
        {
            lid.Restore(previous);
            if (RecoveryNeeded) Message = "合盖设置已恢复";
            RecoveryNeeded = false;
        }
        catch (Exception ex)
        {
            RecoveryNeeded = true;
            Message = "合盖设置未恢复，请重试或检查电源选项。" + ex.Message;
        }
    }

    public void Start()
    {
        if (Active) return;
        Message = "";
        if (RecoveryNeeded) Recover(true);
        if ((options.Protect || options.Lid) && read().Low(options.Threshold))
        {
            Message = $"电量不高于 {options.Threshold}%，未开启防休眠";
            return;
        }
        Started = clock();
        Active = true;
        LidFailed = false;
        ChangeTime(options.Minutes);
        Update();
    }

    public void Stop(string reason = "")
    {
        Active = false;
        End = null;
        release();
        if (!RecoveryNeeded) Message = reason;
        if (lid.IsHeld || RecoveryNeeded) Recover(RecoveryNeeded);
    }

    public void Update(bool retryLid = false)
    {
        if (!Active) return;
        var power = read();
        if ((options.Protect || options.Lid) && power.Low(options.Threshold))
        {
            Stop($"电量 {power.Level}%，已停止防休眠");
            return;
        }
        if (Remaining == TimeSpan.Zero) { Stop("计时结束，已恢复正常休眠"); return; }
        try { request(options.Display); }
        catch (Exception ex) { Stop("无法申请电源请求，" + ex.Message); return; }

        if (retryLid) { LidFailed = false; if (!RecoveryNeeded) Message = ""; }
        if (!options.Lid || !power.Known || !power.Closed.HasValue)
        {
            if (lid.IsHeld) Recover();
            return;
        }
        if (LidFailed || RecoveryNeeded) return;
        try { lid.Set(power.Level > options.Threshold); }
        catch (Exception ex)
        {
            LidFailed = true;
            Message = "合盖模式未生效，" + ex.Message;
            Recover();
        }
    }
}
