using Urrox.Services;

namespace Urrox.Ui;

/// <summary>التنقل بين الصفحات من أي مكان</summary>
public static class Nav
{
    public static MainWindow Main => (MainWindow)System.Windows.Application.Current.MainWindow;

    public static void Go(string section) => Main.Go(section);
    public static void Details(Vod v) => Main.Push(new Pages.DetailsPage(v));
    public static void Live(Channel c) => Main.OpenLive(c);
    public static void Search(string q = null) => Main.OpenSearch(q);
    public static void Back() => Main.Back();

    /// <summary>يشغل عنصر من السجل (متابعة المشاهدة)</summary>
    public static async void Resume(HistoryItem h)
    {
        if (h.Type == "live")
        {
            var c = await Catalog.FindChannel(h.Key.Replace("live:", ""));
            if (c != null) Live(c);
            return;
        }
        if (h.Type == "episode" && !string.IsNullOrEmpty(h.SeriesId))
        {
            var s = await Catalog.FindVod(true, h.SeriesId);
            if (s != null) { await Player.PlayerWindow.PlaySeries(s, h.Key.Replace("ep:", ""), Store.ResumePoint(h.Key)); return; }
        }
        if (h.Type == "movie")
        {
            var m = await Catalog.FindVod(false, h.Key.Replace("movie:", ""));
            if (m != null) { Player.PlayerWindow.PlayMovie(m, Store.ResumePoint(h.Key)); return; }
        }
        if (!string.IsNullOrEmpty(h.Url)) Player.PlayerWindow.PlayUrl(h.Title, h.Url, Store.ResumePoint(h.Key));
    }
}

/// <summary>كل صفحة: تعرف إذا انعرضت أو اختفت (عشان توقف أي شي شغال وقت المغادرة)</summary>
public class View : System.Windows.Controls.UserControl
{
    public virtual void Shown() { }
    public virtual void Hidden() { }
    public virtual string Section => "";
}
