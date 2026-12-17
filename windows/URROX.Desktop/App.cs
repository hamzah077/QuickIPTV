using System.Windows;
using System.Windows.Threading;
using Urrox.Services;

namespace Urrox;

public static class Program
{
    [STAThread]
    public static void Main()
    {
        var app = new App();
        app.Run();
    }
}

public class App : Application
{
    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        ShutdownMode = ShutdownMode.OnMainWindowClose;
        DispatcherUnhandledException += OnError;
        Resources.MergedDictionaries.Add(new ResourceDictionary { Source = new Uri("pack://application:,,,/URROX;component/Ui/Styles.xaml") });
        Store.Load();
        Diag.Begin(); Ui.Motion.Init();
        Ui.Theme.Apply();
        Tmdb.Load();
        Ui.Img.Trim();
        var flush = new DispatcherTimer { Interval = TimeSpan.FromSeconds(20) };
        flush.Tick += (_, _) => Tmdb.Flush();
        flush.Start();
        var w = new Shell.MainWindow();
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
        // one broken screen must not take the whole app down
        Diag.Error("unhandled", e.Exception);
        try { File.AppendAllText(Path.Combine(Store.Dir, "errors.log"), DateTime.Now + " " + e.Exception + "\n\n"); } catch { }
        e.Handled = true;
        try { Shell.MainWindow.Current?.ShowError(e.Exception); } catch { }
    }
}
