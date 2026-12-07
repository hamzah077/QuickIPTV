using System.Windows;
using System.Windows.Threading;
using Urrox.Services;

namespace Urrox;

public partial class App : Application
{
    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        DispatcherUnhandledException += OnError;
        Store.Load();
        Ui.Theme.Apply();
        Tmdb.Load();
        var flush = new DispatcherTimer { Interval = TimeSpan.FromSeconds(20) };
        flush.Tick += (_, _) => Tmdb.Flush();
        flush.Start();
        var w = new MainWindow();
        MainWindow = w;
        w.Show();
    }

    protected override void OnExit(ExitEventArgs e)
    {
        Tmdb.Flush();
        Store.Save();
        base.OnExit(e);
    }

    void OnError(object s, DispatcherUnhandledExceptionEventArgs e)
    {
        // ما نطيح التطبيق كامل بسبب خطأ بشاشة وحدة
        try { System.IO.File.AppendAllText(System.IO.Path.Combine(Store.Dir, "errors.log"), DateTime.Now + " " + e.Exception + "\n\n"); } catch { }
        e.Handled = true;
        try { (MainWindow as Urrox.MainWindow)?.ShowError(e.Exception); } catch { }
    }
}
