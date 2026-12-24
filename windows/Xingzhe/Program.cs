using System;
using System.IO;
using System.Threading;
using System.Windows;
using Microsoft.Win32;

namespace Xingzhe;

internal static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        if (args is ["--watch", var pid, var session] && int.TryParse(pid, out int id) &&
            Guid.TryParseExact(session, "N", out var owner))
            return Watcher.Run(id, owner);

        bool preview = args is ["--preview"];
        using var signal = new EventWaitHandle(false, EventResetMode.AutoReset,
            preview ? null : @"Local\Xingzhe.Show.v1", out bool created);
        if (!created) { signal.Set(); return 0; }

        try
        {
            var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            using var panel = new Panel(preview);
            var wait = ThreadPool.RegisterWaitForSingleObject(signal,
                (_, _) => app.Dispatcher.BeginInvoke(() => panel.Open()), null, -1, false);
            try
            {
                app.SessionEnding += (_, _) => panel.Dispose();
                app.Exit += (_, _) => panel.Dispose();
                app.Startup += (_, _) =>
                {
                    panel.Initialize(args is ["--login"]);
                    if (preview) panel.RunPreview();
                };
                return app.Run();
            }
            finally { wait.Unregister(null); }
        }
        catch (Exception ex)
        {
            try
            {
                Directory.CreateDirectory(Storage.Folder);
                File.WriteAllText(Path.Combine(Storage.Folder, "startup-error.txt"), ex.ToString());
            }
            catch { }
            if (!preview) MessageBox.Show("醒着遇到问题，已停止运行。\n" + ex.GetBaseException().Message, "醒着");
            return 1;
        }
    }
}

internal static class Login
{
    const string Key = @"Software\Microsoft\Windows\CurrentVersion\Run";
    const string Name = "Xingzhe";
    public static bool Enabled
    {
        get
        {
            using var key = Registry.CurrentUser.OpenSubKey(Key);
            return key?.GetValue(Name) is string value && value == Command;
        }
        set
        {
            using var key = Registry.CurrentUser.CreateSubKey(Key);
            if (value) key.SetValue(Name, Command);
            else if (key.GetValue(Name) as string == Command) key.DeleteValue(Name, false);
        }
    }
    static string Command => $"\"{Environment.ProcessPath}\" --login";
}
