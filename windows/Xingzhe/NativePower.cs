using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace Xingzhe;

/// Power requests last only as long as their handles. Lid policy is managed separately.
internal sealed class PowerRequests : IDisposable
{
    [StructLayout(LayoutKind.Sequential)]
    struct Reason
    {
        public uint Version, Flags;
        public IntPtr Text;
        // Space for the larger REASON_CONTEXT.Detailed union member on x64.
        public IntPtr Reserved1, Reserved2;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern SafeFileHandle PowerCreateRequest(ref Reason reason);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool PowerSetRequest(SafeFileHandle handle, int kind);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool PowerClearRequest(SafeFileHandle handle, int kind);

    SafeFileHandle? system, display;
    static SafeFileHandle Request(int kind, string name)
    {
        var reason = new Reason { Flags = 1, Text = Marshal.StringToHGlobalUni(name) };
        try
        {
            var handle = PowerCreateRequest(ref reason);
            if (!handle.IsInvalid && PowerSetRequest(handle, kind)) return handle;
            var error = new Win32Exception(Marshal.GetLastWin32Error());
            handle.Dispose();
            throw error;
        }
        finally { Marshal.FreeHGlobal(reason.Text); }
    }

    static void Release(ref SafeFileHandle? handle, int kind)
    {
        if (handle is null) return;
        PowerClearRequest(handle, kind);
        handle.Dispose();
        handle = null;
    }

    public void Apply(bool light)
    {
        system ??= Request(1, "Xingzhe · 醒着 · 防止空闲睡眠");
        if (light) display ??= Request(0, "Xingzhe · 醒着 · 屏幕常亮");
        else Release(ref display, 0);
    }

    public void Dispose()
    {
        Release(ref display, 0);
        Release(ref system, 1);
    }
}

internal static class NativePower
{
    internal const int Broadcast = 0x218, Changed = 0x8013, Suspend = 4, Resume = 18;
    internal static readonly Guid Lid = new("BA3E0F4D-B817-4094-A2D1-D56379E6A0F3");
    internal static readonly Guid Battery = new("A7AD8041-B45A-4CAE-87A3-EECBB468A9E1");
    internal static readonly Guid Source = new("5D3E9A59-E9D5-4B00-A6BD-FF34FF516548");
    [DllImport("user32.dll", SetLastError = true)]
    internal static extern IntPtr RegisterPowerSettingNotification(IntPtr hwnd, in Guid setting, int flags);
    [DllImport("user32.dll")]
    internal static extern bool UnregisterPowerSettingNotification(IntPtr notification);

    [StructLayout(LayoutKind.Sequential)]
    struct PowerStatus
    {
        public byte Line, Flags, Percent, Saver;
        public uint Lifetime, FullLifetime;
    }
    [DllImport("kernel32.dll")]
    static extern bool GetSystemPowerStatus(out PowerStatus status);

    [DllImport("powrprof.dll")]
    static extern uint CallNtPowerInformation(int level, IntPtr input, int length, out uint flags, int size);

    // SystemExecutionState is global. Absence of the bit tells us the request
    // is no longer effective. Presence alone cannot identify its owner.
    internal static uint? ExecutionFlags() =>
        CallNtPowerInformation(16, IntPtr.Zero, 0, out uint result, 4) == 0 ? result : null;

    internal static PowerSample Read(bool? closed)
    {
        if (!GetSystemPowerStatus(out var s)) return new(null, null, closed);
        return new(s.Line switch { 0 => false, 1 => true, _ => null },
            s.Percent <= 100 && (s.Flags & 128) == 0 ? s.Percent : null, closed);
    }
}

internal interface ILidPolicy
{
    Guid Active();
    uint Read(Guid scheme, bool ac);
    void Write(Guid scheme, bool ac, uint value);
    void Apply(Guid scheme);
}

internal sealed class WindowsLidPolicy : ILidPolicy
{
    static readonly Guid Buttons = new("4f971e89-eebd-4455-a8de-9e59040e7347");
    static readonly Guid Action = new("5ca83367-6e45-459f-a27b-476b1d01c936");

    [DllImport("powrprof.dll")]
    static extern uint PowerGetActiveScheme(IntPtr key, out IntPtr scheme);
    [DllImport("kernel32.dll")]
    static extern IntPtr LocalFree(IntPtr address);
    [DllImport("powrprof.dll")]
    static extern uint PowerSetActiveScheme(IntPtr key, in Guid scheme);
    [DllImport("powrprof.dll")]
    static extern uint PowerReadACValueIndex(IntPtr key, in Guid scheme, in Guid group, in Guid setting, out uint index);
    [DllImport("powrprof.dll")]
    static extern uint PowerReadDCValueIndex(IntPtr key, in Guid scheme, in Guid group, in Guid setting, out uint index);
    [DllImport("powrprof.dll")]
    static extern uint PowerWriteACValueIndex(IntPtr key, in Guid scheme, in Guid group, in Guid setting, uint index);
    [DllImport("powrprof.dll")]
    static extern uint PowerWriteDCValueIndex(IntPtr key, in Guid scheme, in Guid group, in Guid setting, uint index);

    static void Check(uint code)
    {
        if (code != 0) throw new Win32Exception((int)code);
    }

    public Guid Active()
    {
        Check(PowerGetActiveScheme(IntPtr.Zero, out var ptr));
        try { return Marshal.PtrToStructure<Guid>(ptr); }
        finally { LocalFree(ptr); }
    }
    public uint Read(Guid scheme, bool ac)
    {
        uint index;
        Check(ac ? PowerReadACValueIndex(IntPtr.Zero, scheme, Buttons, Action, out index)
                 : PowerReadDCValueIndex(IntPtr.Zero, scheme, Buttons, Action, out index));
        return index;
    }
    public void Write(Guid scheme, bool ac, uint value)
    {
        Check(ac ? PowerWriteACValueIndex(IntPtr.Zero, scheme, Buttons, Action, value)
                 : PowerWriteDCValueIndex(IntPtr.Zero, scheme, Buttons, Action, value));
    }
    public void Apply(Guid scheme)
    {
        if (Active() != scheme) throw new InvalidOperationException("电源方案已切换");
        Check(PowerSetActiveScheme(IntPtr.Zero, scheme));
    }
}
