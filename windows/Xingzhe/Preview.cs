using System;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace Xingzhe;

// Exercise the real desktop controls without persisting preferences, writing a
// lid policy or putting the computer to sleep. Only render the app's own visual.
internal partial class Panel
{
    internal void RunPreview()
    {
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(1200) };
        int phase = 0;
        timer.Tick += (_, _) =>
        {
            try
            {
                switch (phase++)
                {
                    case 0:
                        Capture("idle");
                        if (!tray.Visible || awake.Active) throw new Exception("Initial state");
                        ((RadioButton)Times.Children[2]).IsChecked = true;
                        ((RadioButton)Times.Children[2]).RaiseEvent(new RoutedEventArgs(RadioButton.ClickEvent));
                        Cup.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                        if (!awake.Active || awake.Remaining?.TotalMinutes < 119) throw new Exception("Two hour timer");
                        break;
                    case 1:
                        Display.IsChecked = true;
                        Display.RaiseEvent(new RoutedEventArgs(CheckBox.ClickEvent));
                        Plus.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                        if (!prefs.Display || prefs.Threshold != 21) throw new Exception("Option controls");
                        Capture("active");
                        break;
                    case 2:
                        Cup.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                        if (awake.Active) throw new Exception("Switch off");
                        Hide(); Open();
                        if (!IsVisible) throw new Exception("Reopen");
                        watcher.Ensure();
                        File.WriteAllText("preview-result.txt",
                            $"OK tray={tray.Visible}, lidClosed={closed}, notifications={subscriptions.Count}, " +
                            $"watcher={watcher.Running}, duration={prefs.Minutes}, display={prefs.Display}, " +
                            $"limit={prefs.Threshold}, finalActive={awake.Active}");
                        timer.Stop();
                        Dispose();
                        Application.Current.Shutdown();
                        break;
                }
            }
            catch (Exception ex)
            {
                timer.Stop();
                File.WriteAllText("preview-result.txt", ex.ToString());
                Dispose();
                Application.Current.Shutdown(1);
            }
        };
        timer.Start();
    }

    void Capture(string name)
    {
        UpdateLayout();
        var bmp = new RenderTargetBitmap((int)Math.Ceiling(Scaler.ActualWidth * 1.5),
            (int)Math.Ceiling(Scaler.ActualHeight * 1.5), 144, 144, PixelFormats.Pbgra32);
        bmp.Render(Scaler);
        var png = new PngBitmapEncoder();
        png.Frames.Add(BitmapFrame.Create(bmp));
        using var output = File.Create("preview-" + name + ".png");
        png.Save(output);
    }
}
