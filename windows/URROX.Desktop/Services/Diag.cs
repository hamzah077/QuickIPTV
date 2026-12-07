using System.Diagnostics;

namespace Urrox.Services;

/// <summary>
/// تشخيص التشغيل: كل خطوة تنكتب بـ startup.log وتطلع بسطر صغير أسفل القائمة الجانبية،
/// ومراقب يكتب لو الواجهة علّقت (عشان نعرف وين وقفت بالضبط).
/// </summary>
public static class Diag
{
    static readonly string file = Path.Combine(Store.Dir, "startup.log");
    static readonly Stopwatch sw = Stopwatch.StartNew();
    public static string Last { get; private set; } = "";
    public static event Action<string> Stepped;
    static int ping;

    public static void Begin()
    {
        try { Directory.CreateDirectory(Store.Dir); File.WriteAllText(file, $"URROX {typeof(Diag).Assembly.GetName().Version} {DateTime.Now:yyyy-MM-dd HH:mm:ss}\n"); } catch { }
        // مراقب: لو الواجهة ما ردت ٤ ثواني نكتب آخر خطوة
        var t = new Thread(() =>
        {
            while (true)
            {
                Thread.Sleep(2000);
                var app = System.Windows.Application.Current;
                if (app == null) return;
                var my = Interlocked.Increment(ref ping);
                try { app.Dispatcher.BeginInvoke(new Action(() => Interlocked.Exchange(ref ping, 0))); } catch { return; }
                Thread.Sleep(4000);
                if (Volatile.Read(ref ping) == my) Write("!! الواجهة معلقة من 4 ثواني — آخر خطوة: " + Last);
            }
        }) { IsBackground = true, Name = "ui-watchdog" };
        t.Start();
    }

    public static void Step(string s)
    {
        Last = s;
        Write(s);
        try { Stepped?.Invoke(s); } catch { }
    }

    public static void Error(string where, Exception e) => Write("ERROR " + where + ": " + e);

    static void Write(string s)
    {
        try { lock (file) File.AppendAllText(file, $"[{sw.ElapsedMilliseconds,6} ms] {s}\n"); } catch { }
    }
}
