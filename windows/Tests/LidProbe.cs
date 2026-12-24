using System.Diagnostics;
using System.Runtime.InteropServices;
using Xingzhe;

// Explicit integration test, never run by build.ps1. Only proceed with an
// open lid, no other instance, and the original AC=Sleep/DC=Sleep settings.
internal sealed class LidProbe : NativeWindow, IDisposable
{
    readonly IntPtr registration;
    bool? closed;
    LidProbe()
    {
        CreateHandle(new CreateParams());
        registration = NativePower.RegisterPowerSettingNotification(Handle, NativePower.Lid, 0);
        if (registration == IntPtr.Zero) throw new InvalidOperationException("No lid notifications");
    }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == NativePower.Broadcast && m.WParam.ToInt32() == NativePower.Changed &&
            Marshal.PtrToStructure<Guid>(m.LParam) == NativePower.Lid)
            closed = Marshal.ReadInt32(m.LParam, 20) != 1;
        base.WndProc(ref m);
    }

    public void Dispose()
    {
        NativePower.UnregisterPowerSettingNotification(registration);
        DestroyHandle();
    }

    void RequireOpen()
    {
        for (int i = 0; i < 60; i++)
        {
            Application.DoEvents();
            if (closed.HasValue) break;
            Thread.Sleep(50);
        }
        if (closed != false || !NativePower.Read(closed).Known || NativePower.Read(closed).Level <= 30)
            throw new Exception("Need open lid and battery over 30%");
    }

    static void Verify(WindowsLidPolicy p, Guid plan, uint expected)
    {
        var ac = p.Read(plan, true);
        var dc = p.Read(plan, false);
        Console.WriteLine($"AC={ac} DC={dc}");
        if (p.Active() != plan || ac != expected || dc != expected)
            throw new Exception("Unexpected power policy");
    }
    static string Name(Guid id) => @"Local\Xingzhe.Test." + id.ToString("N");

    public static void Run()
    {
        using var only = new EventWaitHandle(false, EventResetMode.AutoReset,
            @"Local\Xingzhe.Show.v1", out bool created);
        if (!created || File.Exists(Storage.Backup)) throw new Exception("Close the app and restore its settings first");
        using var window = new LidProbe();
        var policy = new WindowsLidPolicy();
        var scheme = policy.Active();
        Verify(policy, scheme, 1);
        var nonce = Guid.NewGuid();
        using var monitor = new Watcher(nonce);
        monitor.Ensure();
        var control = new LidOverride(policy, Storage.Backup, nonce, monitor.Ensure);
        window.RequireOpen();
        try
        {
            control.Set(true);
            Verify(policy, scheme, 0);
        }
        finally { control.Restore(); }
        Verify(policy, scheme, 1);
        Console.WriteLine("Normal restore OK");
        var childId = Guid.NewGuid();
        using var ready = new EventWaitHandle(false, EventResetMode.ManualReset, Name(childId));
        var fallback = new LidOverride(policy, Storage.Backup, childId, () => {});
        using var child = Process.Start(new ProcessStartInfo(Environment.ProcessPath!, "--lid-child " + childId.ToString("N"))
            { UseShellExecute = false, CreateNoWindow = true })!;
        try
        {
            if (!ready.WaitOne(10000)) throw new Exception("Child not ready");
            Verify(policy, scheme, 0);
            child.Kill();
            child.WaitForExit();
            var elapsed = Stopwatch.StartNew();
            while (File.Exists(Storage.Backup) && elapsed.ElapsedMilliseconds < 6000) Thread.Sleep(40);
            Verify(policy, scheme, 1);
            if (File.Exists(Storage.Backup)) throw new Exception("Watchdog journal retained");
            Console.WriteLine($"Watcher restore OK within {elapsed.ElapsedMilliseconds} ms");
        }
        finally
        {
            if (!child.HasExited) { child.Kill(); child.WaitForExit(); }
            fallback.Restore();
        }
    }

    public static void Child(Guid owner)
    {
        using var ready = EventWaitHandle.OpenExisting(Name(owner));
        using var window = new LidProbe();
        var policy = new WindowsLidPolicy();
        Verify(policy, policy.Active(), 1);
        using var monitor = new Watcher(owner);
        monitor.Ensure();
        window.RequireOpen();
        var guard = new LidOverride(policy, Storage.Backup, owner, monitor.Ensure);
        try { guard.Set(true); ready.Set(); Thread.Sleep(4000); }
        finally { guard.Restore(); }
    }
}
