using System;
using System.Diagnostics;
using System.IO;
using System.Text.Json;
using System.Threading;

namespace Xingzhe;

internal static class Storage
{
    public static readonly string Folder = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Xingzhe", "Windows");
    public static string Backup => Path.Combine(Folder, "lid-restore.json");
    public static void Save<T>(string path, T value)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        string temp = path + ".new";
        using (var f = new FileStream(temp, FileMode.Create, FileAccess.Write, FileShare.None))
        {
            JsonSerializer.Serialize(f, value);
            f.Flush(true);
        }
        File.Move(temp, path, true);
    }
}

// We only ever override a policy with 0 (do nothing). A different current value
// belongs to the system or user and must never be overwritten during recovery.
internal sealed class LidOverride(ILidPolicy policy, string path, Guid owner, Action ensureWatcher)
{
    internal sealed record Backup(Guid Scheme, uint AC, uint DC, bool OverrideDC, Guid Owner);
    Backup? held;
    public bool IsHeld => held != null;

    static void Locked(Action action)
    {
        using var gate = new Mutex(false, @"Local\Xingzhe.LidPolicy.v1");
        try { if (!gate.WaitOne(5000)) throw new TimeoutException("电源设置正忙，请稍后重试"); }
        catch (AbandonedMutexException) { /* previous application crashed */ }
        try { action(); }
        finally { gate.ReleaseMutex(); }
    }

    public void Set(bool batteryAllowed)
    {
        ensureWatcher();
        Locked(() =>
        {
            if (held == null)
            {
                if (File.Exists(path)) throw new IOException("上次的合盖设置尚未恢复");
                var scheme = policy.Active();
                var b = new Backup(scheme, policy.Read(scheme, true), policy.Read(scheme, false), batteryAllowed, owner);
                Validate(b);
                Storage.Save(path, b);
                held = b;
                if (b.AC != 0) policy.Write(scheme, true, 0);
                if (batteryAllowed && b.DC != 0) policy.Write(scheme, false, 0);
                if (b.AC != 0 || (batteryAllowed && b.DC != 0)) policy.Apply(scheme);
            }
            else
            {
                Verify(held);
                if (held.OverrideDC == batteryAllowed) return;
                var next = held with { OverrideDC = batteryAllowed };
                // Save intent before overriding, clear it only after restoration.
                if (batteryAllowed) Storage.Save(path, next);
                if (held.DC != 0)
                {
                    policy.Write(held.Scheme, false, batteryAllowed ? 0 : held.DC);
                    policy.Apply(held.Scheme);
                }
                if (!batteryAllowed) Storage.Save(path, next);
                held = next;
            }
            Verify(held);
        });
    }

    void Verify(Backup b)
    {
        if (policy.Active() != b.Scheme || policy.Read(b.Scheme, true) != 0 ||
            policy.Read(b.Scheme, false) != (b.OverrideDC ? 0 : b.DC))
            throw new InvalidOperationException("合盖设置已被更改，已停止接管");
    }

    static void Validate(Backup b)
    {
        if (b.Scheme == Guid.Empty || b.AC > 3 || b.DC > 3 || b.Owner == Guid.Empty)
            throw new InvalidDataException("合盖备份无效");
    }

    // Called on normal exit, from the process watcher, and before the next launch.
    public void Restore(bool previousLaunch = false)
    {
        Locked(() =>
        {
            if (!File.Exists(path))
            {
                if (held != null) throw new IOException("找不到合盖备份");
                return;
            }
            var b = JsonSerializer.Deserialize<Backup>(File.ReadAllText(path)) ?? throw new InvalidDataException();
            Validate(b);
            if (!previousLaunch && b.Owner != owner) return;
            Exception? error = null;
            bool apply = false;
            void RestoreOne(bool ac, uint original)
            {
                if (original == 0) return;
                try
                {
                    uint current = policy.Read(b.Scheme, ac);
                    if (current == 0)
                    {
                        policy.Write(b.Scheme, ac, original);
                        if (policy.Read(b.Scheme, ac) != original) throw new IOException("未能还原合盖动作");
                    }
                    // An earlier attempt might have written the value but failed to apply it.
                    if (current == 0 || current == original) apply = true;
                }
                catch (Exception ex) { error ??= ex; }
            }
            RestoreOne(true, b.AC);
            if (b.OverrideDC) RestoreOne(false, b.DC);
            if (apply && policy.Active() == b.Scheme) policy.Apply(b.Scheme);
            if (error != null) throw error;
            File.Delete(path);
            held = null;
        });
    }
}

internal sealed class Watcher(Guid owner) : IDisposable
{
    Process? child;
    public bool Running => child is { HasExited: false };
    static string Signal(Guid id) => @"Local\Xingzhe.Recovery." + id.ToString("N");
    public void Ensure()
    {
        if (Running) return;
        child?.Dispose();
        using var ready = new EventWaitHandle(false, EventResetMode.ManualReset, Signal(owner));
        child = Process.Start(new ProcessStartInfo(Environment.ProcessPath!)
        {
            UseShellExecute = false, CreateNoWindow = true,
            ArgumentList = { "--watch", Environment.ProcessId.ToString(), owner.ToString("N") }
        });
        if (!ready.WaitOne(6000) || !Running) throw new IOException("合盖恢复进程未就绪");
    }

    public static int Run(int pid, Guid owner)
    {
        try
        {
            using var parent = Process.GetProcessById(pid);
            if (parent.HasExited || !string.Equals(parent.MainModule?.FileName, Environment.ProcessPath,
                    StringComparison.OrdinalIgnoreCase)) return 2;
            using (var ready = EventWaitHandle.OpenExisting(Signal(owner))) ready.Set();
            parent.WaitForExit();
            var guard = new LidOverride(new WindowsLidPolicy(), Storage.Backup, owner, () => { });
            for (int i = 0; i < 3; i++)
            {
                try { guard.Restore(); return 0; }
                catch { Thread.Sleep(500); }
            }
        }
        catch { /* A retained journal is retried on the next launch. */ }
        return 1;
    }
    public void Dispose() => child?.Dispose();
}
