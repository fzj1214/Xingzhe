using Xingzhe;
using System.Diagnostics;
using System.Runtime.InteropServices;

if (args is ["--watch", var parentId, var nonce])
{
    Environment.ExitCode = Watcher.Run(int.Parse(parentId), Guid.ParseExact(nonce, "N"));
    return;
}
if (args is ["--lid-roundtrip"])
{
    LidProbe.Run();
    return;
}
if (args is ["--lid-child", var token] && Guid.TryParseExact(token, "N", out var session))
{
    LidProbe.Child(session);
    return;
}
if (args is ["--hold"])
{
    using var hold = new PowerRequests();
    hold.Apply(true);
    Console.WriteLine("ready");
    Thread.Sleep(15000);
    return;
}
if (args is ["--native"])
{
    NativeProbe.Run();
    return;
}
if (args is ["--observe"])
{
    NativeProbe.Observe();
    return;
}

int count = 0;
void Check(bool condition, string name)
{
    if (!condition) throw new Exception($"FAILED {name}");
    Console.WriteLine($"PASS {++count:D2} {name}");
}
var folder = Directory.CreateTempSubdirectory("XingzheChecks-").FullName;
string backup = Path.Combine(folder,"lid.json");
var p = new Preferences { Lid = true, Threshold = 30, Minutes = 30 };
var now = DateTimeOffset.UtcNow;
var source = new PowerSample(false, 31, true);
var fake = new TestPolicy();
var lid = new LidOverride(fake, backup, Guid.NewGuid(), () => {});
bool requested = false, display = false;
var c = new AwakeController(p, lid, bright => { requested = true; display = bright; },
    () => requested = display = false, () => source, () => now);

c.Start();
Check(c.Active && c.LidActive && requested && !display && fake.AC == 0 && fake.DC == 0, "above limit");
source = new(false, 30, true);
c.Update(); c.Update();
Check(!c.Active && !requested && !display && !File.Exists(backup) && fake.AC == 1 && fake.DC == 2,
    "threshold clears requests and restores lid settings");
c.Start();
Check(!c.Active && !requested, "reject low battery on startup");
foreach (bool closed in new[] { true, false })
{
    source = new(false,31,closed);
    p.Display = true;
    c.Start();
    source = new(false,29,closed);
    c.Update();
    Check(!c.Active && !requested && !display && !c.LidActive && fake.AC == 1 && fake.DC == 2,
        $"drop past threshold with closed={closed}");
}
source = new(true,25,true); c.Start();
Check(fake.AC == 0 && fake.DC == 2, "plugged low preserves original DC action");
source = new(false,25,true); c.Update();
Check(!c.Active && !requested && fake.AC == 1 && fake.DC == 2, "unplug low and closed");
source = new(true,24,true); c.Start(); source = new(true,31,true); c.Update();
Check(fake.DC == 0, "charged above threshold while plugged");
source = new(false,31,true); c.Update();
Check(c.LidActive, "unplug above threshold");
foreach (PowerSample unknown in new PowerSample[] { new(false,null,true), new(null,31,true), new(false,31,null) })
{
    source = unknown; c.Update();
    Check(!c.LidActive && fake.AC == 1 && fake.DC == 2, "unknown status releases lid override");
    source = new(false,31,true); c.Update();
    Check(c.LidActive, "known status reapplies lid override");
}
c.Stop();
p.Display = false;
source = new(true,100,false); c.Start();
p.Display = true; c.Update();
Check(display && requested, "display also requests system");
p.Display = false; c.Update();
Check(!display && requested, "display off leaves system requested");
now = now.AddMinutes(20); c.ChangeTime(60);
Check(c.Remaining == TimeSpan.FromHours(1) && c.Fraction == 1, "change duration restarts timer");
now = now.AddMinutes(60); c.Update();
Check(!requested && !c.Active && fake.AC == 1, "expiry restores without forced sleep");
foreach (int minutes in Preferences.Durations)
{
    c.ChangeTime(minutes); c.Start(); now = now.AddHours(9); c.Update();
    Check(c.Active == (minutes == 0), $"duration {minutes} min");
    c.Stop();
}
Check(AwakeController.Countdown(TimeSpan.FromMilliseconds(1)) == "0:01" &&
    AwakeController.Countdown(TimeSpan.FromSeconds(3725)) == "1:02:05", "clock rounding");
fake.FailDC = true; c.Start();
Check(c.Active && c.LidFailed && !c.LidActive && fake.AC == 1 && !File.Exists(backup), "rollback partial write");
c.Stop(); fake.FailDC = false;
c.Start(); fake.DC = 3; c.Update();
Check(c.LidFailed && fake.DC == 3 && fake.AC == 1, "respect manual policy changes");
c.Stop(); fake.DC = 2;
c.Start(); var old = fake.Scheme; fake.Scheme = Guid.NewGuid(); c.Update();
Check(c.LidFailed && fake.LastApplied == old && fake.AC == 1, "no reactivation of old plan");
c.Stop();
var crashed = new LidOverride(fake,backup,Guid.NewGuid(),()=>{});
crashed.Set(true);
lid.Restore();
Check(File.Exists(backup) && fake.AC == 0, "ignore unrelated watcher");
c.Recover(true);
Check(!File.Exists(backup) && fake.AC == 1 && fake.DC == 2, "startup journal restores");
p.Lid = false; p.Protect = false;
source = new(false,10,true);
c.Start(); c.Update();
Check(c.Active && !c.LidActive, "ordinary mode guard configurable");
c.Stop();
source = new(true,80,false);
p.Protect = true; p.Lid = true;
fake.FailApply = true;
c.Start();
Check(c.LidFailed && c.RecoveryNeeded && File.Exists(backup), "keep journal on failed restore");
fake.FailApply = false;
c.Recover(true);
Check(!c.RecoveryNeeded && !File.Exists(backup) && fake.AC == 1 && fake.DC == 2, "retry recovery");
c.Stop();
source = new(false,31,true);
c.Start(); p.Threshold = 31; c.Update();
Check(!c.Active && !requested, "threshold change reaches limit");
p.Threshold = 30;
c.Start(); p.Lid = false; c.Update();
Check(c.Active && !c.LidActive && fake.AC == 1 && fake.DC == 2, "disable lid leaves ordinary mode");
source = new(false,29,true); c.Update();
Check(!c.Active && !requested, "ordinary battery protection");
var denied = new AwakeController(p,lid,_=>throw new IOException("unavailable"),()=>{},()=>new(true,95,false),()=>now);
denied.Start();
Check(!denied.Active && denied.Message.Contains("unavailable"), "failed request cannot show active");
Directory.Delete(folder);
Console.WriteLine($"All {count} checks passed.");

sealed class TestPolicy : ILidPolicy
{
    public Guid Scheme = Guid.NewGuid(), LastApplied;
    public uint AC = 1, DC = 2;
    public bool FailDC, FailApply;
    public Guid Active() => Scheme;
    public uint Read(Guid scheme, bool ac) => ac ? AC : DC;
    public void Write(Guid scheme, bool ac, uint value)
    {
        if (!ac && FailDC) throw new UnauthorizedAccessException();
        if (ac) AC = value; else DC = value;
    }
    public void Apply(Guid scheme)
    {
        if (FailApply) throw new IOException("scheme apply denied");
        LastApplied = scheme;
    }
}

static class NativeProbe
{
    [StructLayout(LayoutKind.Sequential)]
    struct LastInput { public uint Size, Ticks; }
    [DllImport("user32.dll")]
    static extern bool GetLastInputInfo(ref LastInput input);

    public static void Observe()
    {
        using var hold = new PowerRequests();
        using var log = new StreamWriter("idle-probe.csv") { AutoFlush = true };
        log.WriteLine("utc,elapsedSeconds,idleSeconds,systemRequest,displayRequest,plugged");
        var at = DateTimeOffset.UtcNow;
        hold.Apply(false);
        while (true)
        {
            var sample = NativePower.Read(null);
            var idle = new LastInput { Size = 8 };
            if (!GetLastInputInfo(ref idle) || NativePower.ExecutionFlags() is not uint flags)
                throw new InvalidOperationException("Cannot read current power state");
            uint idleSeconds = unchecked((uint)Environment.TickCount - idle.Ticks) / 1000;
            var now = DateTimeOffset.UtcNow;
            long seconds = (long)(now - at).TotalSeconds;
            log.WriteLine($"{now:O},{seconds},{idleSeconds},{flags & 1},{(flags >> 1) & 1},{sample.Plugged}");
            if (seconds >= 510 || sample.Low(30)) return;
            Thread.Sleep(5000);
        }
    }

    static void Log(string name)
    {
        Thread.Sleep(350);
        if (NativePower.ExecutionFlags() is not uint flags) throw new Exception("Power query failed");
        Console.WriteLine($"{name}: system={flags & 1} display={(flags >> 1) & 1}");
    }

    public static void Run()
    {
        var policy = new WindowsLidPolicy();
        var scheme = policy.Active();
        Console.WriteLine($"native {NativePower.Read(null)} scheme={scheme} AC={policy.Read(scheme,true)} DC={policy.Read(scheme,false)}");
        Log("before");
        using (var power = new PowerRequests())
        {
            power.Apply(false); Log("system");
            power.Apply(true); power.Apply(true); Log("bright x2");
            power.Apply(false); Log("display off");
        }
        Log("released");
        using var child = Process.Start(new ProcessStartInfo(Environment.ProcessPath!, "--hold")
            { UseShellExecute = false, RedirectStandardOutput = true, CreateNoWindow = true })!;
        if (child.StandardOutput.ReadLine() != "ready") throw new Exception("Child startup failed");
        Log("child");
        child.Kill(); child.WaitForExit();
        Log("after child terminated");
    }
}
