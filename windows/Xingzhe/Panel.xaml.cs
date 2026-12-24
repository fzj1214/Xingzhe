using System;
using System.Collections.Generic;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Forms = System.Windows.Forms;
using Color = System.Windows.Media.Color;
using Brushes = System.Windows.Media.Brushes;
using Point = System.Windows.Point;

namespace Xingzhe;

internal partial class Panel : Window, IDisposable
{
    readonly Preferences prefs;
    readonly PowerRequests requests = new();
    readonly Watcher watcher;
    readonly AwakeController awake;
    readonly bool preview;
    readonly DispatcherTimer tick = new() { Interval = TimeSpan.FromSeconds(1) };
    readonly List<IntPtr> subscriptions = new();
    readonly Icon idleIcon = LoadIcon("Idle.ico"), activeIcon = LoadIcon("Cup.ico");
    readonly Forms.NotifyIcon tray = new();
    readonly Forms.ContextMenuStrip menu = new();
    readonly Forms.ToolStripMenuItem toggle = new(), login = new("登录时自动打开"),
        protect = new("低电量保护"), timeTip = new("托盘提示显示剩余时间");
    readonly SolidColorBrush orange = new(Color.FromRgb(232, 119, 32));
    readonly SolidColorBrush brown = new(Color.FromRgb(131, 101, 77));
    readonly SolidColorBrush gray = new(Color.FromRgb(153, 146, 140));
    bool? closed;
    bool disposed, menuOpen, dragging, updating, anchored;
    int missingRequestTicks;
    bool? lastActive;
    HwndSource? source;
    string lastNotice = "";

    static Icon LoadIcon(string path)
    {
        using var data = Application.GetResourceStream(new Uri(path, UriKind.Relative)).Stream;
        using var icon = new Icon(data, 32, 32);
        return (Icon)icon.Clone();
    }

    PowerSample Sample() => preview ? new(true, 80, false) : NativePower.Read(closed);
    public Panel(bool preview)
    {
        this.preview = preview;
        prefs = preview ? new() : Preferences.Load();
        Guid owner = Guid.NewGuid();
        watcher = new Watcher(owner);
        var policy = new LidOverride(new WindowsLidPolicy(), Storage.Backup, owner, watcher.Ensure);
        awake = new(prefs, policy, requests.Apply, requests.Dispose, Sample,
            () => DateTimeOffset.UtcNow);
        InitializeComponent();
        Display.IsChecked = prefs.Display;
        Lid.IsChecked = prefs.Lid;
        Lid.IsEnabled = !preview;
        Limit.Text = prefs.Threshold.ToString();
        foreach (int minutes in Preferences.Durations)
        {
            var button = new RadioButton
            {
                Content = minutes switch { 0 => "不限时", 30 => "30 分钟", _ => $"{minutes / 60} 小时" },
                IsChecked = minutes == prefs.Minutes, GroupName = "Duration"
            };
            button.Click += (_, _) =>
            {
                if (minutes == prefs.Minutes) return;
                awake.ChangeTime(minutes);
                SaveAndRefresh();
            };
            Times.Children.Add(button);
        }
        Cup.Click += (_, _) => Toggle();
        Display.Click += (_, _) => { prefs.Display = Display.IsChecked == true; SaveAndRefresh(); };
        Lid.Click += (_, _) =>
        {
            prefs.Lid = Lid.IsChecked == true;
            SaveAndRefresh(true);
        };
        Minus.Click += (_, _) => SetThreshold(prefs.Threshold - 1);
        Plus.Click += (_, _) => SetThreshold(prefs.Threshold + 1);
        Limit.GotKeyboardFocus += (_, _) => Limit.SelectAll();
        Limit.LostKeyboardFocus += (_, _) =>
            SetThreshold(int.TryParse(Limit.Text, out int val) ? val : prefs.Threshold);
        Limit.KeyDown += (_, e) =>
        {
            if (e.Key == Key.Enter) { Cup.Focus(); e.Handled = true; }
        };
        Dismiss.Click += (_, _) => Hide();
        KeyDown += (_, e) => { if (e.Key == Key.Escape) Hide(); };
        Closing += (_, e) => { if (!disposed) { e.Cancel = true; Hide(); } };
        Deactivated += (_, _) => Dispatcher.BeginInvoke(() =>
        {
            if (!disposed && !preview && !menuOpen && !IsActive && !dragging) Hide();
        });
        Header.MouseLeftButtonDown += (_, e) =>
        {
            if (e.ButtonState != MouseButtonState.Pressed) return;
            anchored = false;
            dragging = true;
            try { DragMove(); } finally { dragging = false; }
        };
        SizeChanged += (_, _) =>
        {
            if (anchored && IsVisible && !disposed)
                Dispatcher.BeginInvoke(() => { if (anchored && IsVisible && !disposed) Anchor(); });
        };
        NoticeAction.Click += (_, _) =>
        {
            if (awake.RecoveryNeeded) awake.Recover(true);
            else awake.Message = "";
            RenderState();
        };
        InitMenu();
        tick.Tick += (_, _) =>
        {
            Refresh();
            if (!awake.Active || NativePower.ExecutionFlags() is not uint flags || (flags & 1) != 0)
                missingRequestTicks = 0;
            else if (++missingRequestTicks >= 3)
            {
                awake.Stop("Windows 已停止保持唤醒，已结束本次计时");
                RenderState();
            }
        };
    }

    void SetThreshold(int value)
    {
        value = Math.Clamp(value, 1, 100);
        Limit.Text = value.ToString();
        if (prefs.Threshold == value) return;
        prefs.Threshold = value;
        SaveAndRefresh();
    }

    void InitMenu()
    {
        tray.ContextMenuStrip = menu;
        tray.MouseClick += (_, e) =>
        {
            if (e.Button == Forms.MouseButtons.Left)
            {
                if (IsVisible && IsActive) Hide(); else Open();
            }
        };
        menu.Font = new Font("Microsoft YaHei UI", 9);
        menu.Items.Add("显示面板", null, (_, _) => Open());
        toggle.Click += (_, _) => Toggle();
        menu.Items.Add(toggle);
        menu.Items.Add(new Forms.ToolStripSeparator());
        protect.Click += (_, _) => { prefs.Protect = !prefs.Protect; SaveAndRefresh(); };
        timeTip.Click += (_, _) => { prefs.TooltipTime = !prefs.TooltipTime; SaveAndRefresh(); };
        login.Click += (_, _) =>
        {
            if (preview) return;
            try { Login.Enabled = !Login.Enabled; }
            catch (Exception ex) { awake.Message = "无法修改登录项，" + ex.Message; Open(); }
        };
        menu.Items.AddRange(new Forms.ToolStripItem[] { protect, timeTip, login, new Forms.ToolStripSeparator() });
        menu.Items.Add("关于醒着", null, (_, _) => MessageBox.Show(
            "醒着  1.2  ·  Windows x64\n\n基于 fzj1214/Xingzhe 移植，采用 MIT 许可。\n" +
            "合盖时请保持散热通畅。电池供电时 Windows 可能提前待机。\n\n" +
            "https://github.com/fzj1214/Xingzhe", "关于醒着"));
        menu.Items.Add("退出醒着", null, (_, _) => { Dispose(); Application.Current.Shutdown(); });
        menu.Opening += (_, _) =>
        {
            menuOpen = true;
            toggle.Text = awake.Active ? "停止防休眠" : "开启防休眠";
            protect.Text = prefs.Lid ? "低电量保护（合盖模式必需）" : "低电量保护";
            protect.Enabled = !prefs.Lid;
            protect.Checked = prefs.Protect || prefs.Lid;
            timeTip.Checked = prefs.TooltipTime;
            try { login.Checked = Login.Enabled; login.Enabled = !preview; }
            catch { login.Enabled = false; }
        };
        menu.Closed += (_, _) => menuOpen = false;
        Settings.Click += (_, _) =>
        {
            var at = Settings.PointToScreen(new Point(Settings.ActualWidth, Settings.ActualHeight + 3));
            menu.Show(new System.Drawing.Point((int)at.X, (int)at.Y), Forms.ToolStripDropDownDirection.BelowLeft);
        };
    }

    public void Initialize(bool silent)
    {
        if (!preview) awake.Recover(true);
        var hwnd = new WindowInteropHelper(this).EnsureHandle();
        source = HwndSource.FromHwnd(hwnd);
        source.AddHook(OnPowerMessage);
        foreach (Guid setting in new[] { NativePower.Lid, NativePower.Battery, NativePower.Source })
        {
            var handle = NativePower.RegisterPowerSettingNotification(hwnd, setting, 0);
            if (handle != IntPtr.Zero) subscriptions.Add(handle);
        }
        RenderState();
        tray.Visible = true;
        if (!silent || awake.RecoveryNeeded) Open();
        tick.Start();
    }

    [DllImport("user32.dll")]
    static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int w, int h, uint flags);

    public void Open()
    {
        if (disposed) return;
        RenderState();
        if (preview) { Show(); return; }
        anchored = true;
        Anchor();
        Show();
        UpdateLayout();
        Anchor();
        Activate();
        Cup.Focus();
    }

    void Anchor()
    {
        var area = IsVisible ? Forms.Screen.FromHandle(new WindowInteropHelper(this).Handle).WorkingArea
                             : Forms.Screen.FromPoint(Forms.Cursor.Position).WorkingArea;
        var dpi = VisualTreeHelper.GetDpi(this);
        Scaler.MaxHeight = area.Height / dpi.DpiScaleY;
        UpdateLayout();
        SetWindowPos(new WindowInteropHelper(this).Handle, IntPtr.Zero,
            area.Right - (int)Math.Ceiling(ActualWidth * dpi.DpiScaleX),
            area.Bottom - (int)Math.Ceiling(ActualHeight * dpi.DpiScaleY), 0, 0, 0x0015);
    }

    IntPtr OnPowerMessage(IntPtr hwnd, int msg, IntPtr wp, IntPtr lp, ref bool handled)
    {
        if (msg != NativePower.Broadcast || disposed) return IntPtr.Zero;
        int code = wp.ToInt32();
        if (code == NativePower.Changed && lp != IntPtr.Zero && Marshal.ReadInt32(lp, 16) >= 4)
        {
            var setting = Marshal.PtrToStructure<Guid>(lp);
            int value = Marshal.ReadInt32(lp, 20);
            if (setting == NativePower.Lid) closed = value switch { 0 => true, 1 => false, _ => null };
        }
        if (code is NativePower.Suspend or NativePower.Resume)
        {
            // Windows invalidates requests on explicit sleep. Never silently restart a session.
            if (awake.Active) awake.Stop("系统已进入睡眠，防休眠已关闭");
        }
        Dispatcher.BeginInvoke(() => Refresh());
        return IntPtr.Zero;
    }

    void SaveAndRefresh(bool retryLid = false)
    {
        if (!preview)
        {
            try { prefs.Save(); }
            catch (Exception ex) { awake.Message = "设置未保存，" + ex.Message; }
        }
        Refresh(retryLid);
    }
    void Toggle()
    {
        missingRequestTicks = 0;
        if (awake.Active) awake.Stop(); else awake.Start();
        RenderState();
    }
    void Refresh(bool retryLid = false)
    {
        if (disposed || updating || (!awake.Active && !IsVisible && !retryLid)) return;
        updating = true;
        try
        {
            awake.Update(retryLid);
            RenderState();
        }
        finally { updating = false; }
    }

    void RenderState()
    {
        bool on = awake.Active;
        var power = Sample();
        var remaining = awake.Remaining;
        string counter = remaining.HasValue ? $"剩余 {AwakeController.Countdown(remaining.Value)}"
            : $"已持续 {AwakeController.Countdown(awake.Elapsed)}";
        if (on != lastActive)
        {
            lastActive = on;
            tray.Icon = on ? activeIcon : idleIcon;
            Hot.Visibility = Steam.Visibility = on ? Visibility.Visible : Visibility.Hidden;
            Handle.Stroke = Mug.Stroke = on ? Brushes.White : brown;
            Mug.Fill = on ? Brushes.White : Brushes.Transparent;
            Glyph.RenderTransform = new TranslateTransform(0, on ? 0 : -6);
            Dot.Fill = on ? orange : gray;
            Badge.Text = on ? "运行中" : "已关闭";
            State.Text = on ? "保持唤醒中" : "未开启防休眠";
            Cup.ToolTip = on ? "关闭防休眠" : "开启防休眠";
            AutomationProperties.SetName(Cup, (string)Cup.ToolTip);
        }
        Ring.Data = on ? Progress(awake.Fraction) : null;
        tray.Text = on ? "醒着 · " + (prefs.TooltipTime ? counter : "保持唤醒中") : "醒着 · 已关闭";
        var scope = (prefs.Display ? "屏幕常亮" : "允许息屏") + (awake.LidActive ? " · 合盖运行" : "");
        Detail.Text = on ? counter + "  ·  " + scope : "点击杯子开启，" + (prefs.Display ? "同时保持屏幕常亮" : "屏幕仍可自动熄灭");
        EndTime.Text = awake.End is { } end ? (end.LocalDateTime.Date > DateTime.Today ? "明天 " : "")
            + end.ToLocalTime().ToString("HH:mm") + " 结束" : on ? "直到手动关闭" : "";
        OptionHint.Text = on ? "即时生效" : "开启后生效";
        LidHint.Text = !prefs.Lid ? "临时调整系统合盖动作" :
            awake.RecoveryNeeded || awake.LidFailed ? "未接管合盖设置" :
            !power.Known || !closed.HasValue ? "状态未知，沿用系统设置" : $"用电池时须高于 {prefs.Threshold}%";
        string supply = power.Plugged switch { true => "已接电", false => "电池", _ => "电源未知" };
        if (power.Level is int level) supply += $" {level}%";
        Foot.Text = supply + "  ·  " + (prefs.Lid || prefs.Protect
            ? $"电池供电时，≤ {prefs.Threshold}% 停止防休眠" : "低电量保护已关闭");
        if (power.Plugged == false && (on || prefs.Lid)) Foot.Text += "\n现代待机可能提前中断后台任务";
        Foot.ToolTip = "合盖运行时请保持散热通畅。Windows 可能限制电池供电下的持续运行。";
        Limit.IsEnabled = Minus.IsEnabled = Plus.IsEnabled = prefs.Protect || prefs.Lid;
        Notice.Text = awake.Message;
        NoticeBox.Visibility = awake.Message.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        NoticeAction.Content = awake.RecoveryNeeded ? "重试" : "×";
        NoticeAction.Width = awake.RecoveryNeeded ? 44 : 30;
        if (awake.Message != lastNotice && awake.Message.Length > 0 && !IsVisible && !preview)
            tray.ShowBalloonTip(4000, "醒着", awake.Message, Forms.ToolTipIcon.Info);
        lastNotice = awake.Message;
    }

    static Geometry Progress(double fraction)
    {
        const double r = 60.25;
        if (fraction >= 0.99999) return new EllipseGeometry(new Point(67, 67), r, r);
        double a = fraction * 2 * Math.PI;
        var path = new StreamGeometry();
        using var pen = path.Open();
        pen.BeginFigure(new Point(67, 67 - r), false, false);
        pen.ArcTo(new Point(67 + r * Math.Sin(a), 67 - r * Math.Cos(a)), new System.Windows.Size(r, r),
            0, fraction > 0.5, SweepDirection.Clockwise, true, false);
        return path;
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        tick.Stop();
        awake.Stop();
        source?.RemoveHook(OnPowerMessage);
        foreach (var handle in subscriptions) NativePower.UnregisterPowerSettingNotification(handle);
        tray.Visible = false;
        tray.Dispose();
        menu.Dispose();
        idleIcon.Dispose();
        activeIcon.Dispose();
        watcher.Dispose();
    }
}
