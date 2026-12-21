using System.Windows;
using Urrox.Playback;
using Urrox.Services;
using Urrox.Shell;

namespace Urrox.Features;

/// <summary>Entry points that start playback. Stream URLs are only opened here — after the user pressed Play.</summary>
public static class Play
{
    public static void Vod(Vod v, FrameworkElement origin = null)
    {
        if (!v.Series) { Movie(v); return; }
        var h = Hero.ResumeOf(v);
        if (h != null) { History(h); return; }
        MainWindow.Current.Push(new DetailsView(v), origin);
    }

    public static void Movie(Vod v)
    {
        var key = "movie:" + v.Id;
        var local = Downloads.LocalFile(key);
        PlayerView.Open(new PlayRequest
        {
            Item = new PlayItem
            {
                Key = key, Type = "movie", Title = Tmdb.Display(v), Image = Ui.Art.Poster(v), Url = local ?? Catalog.Api.VodUrl(v.Id, v.Ext),
                Start = Store.ResumePoint(key), Local = local != null, Vod = v,
            },
        });
    }

    public static void Episode(Vod series, Episode e, SortedDictionary<int, List<Episode>> seasons, double start = -1)
    {
        PlayerView.Open(new PlayRequest { Item = EpisodeItem(series, e, start), Series = series, Seasons = seasons });
    }

    public static PlayItem EpisodeItem(Vod series, Episode e, double start = -1)
    {
        var key = "ep:" + e.Id;
        var local = Downloads.LocalFile(key);
        return new PlayItem
        {
            Key = key, Type = "episode", Title = Tmdb.Display(series), Sub = Loc.F("S{0} · E{1}", e.Season, e.Num) + (string.IsNullOrWhiteSpace(e.Title) || e.Title.Contains(series.Name) ? "" : " · " + e.Title),
            Image = string.IsNullOrEmpty(e.Image) ? Ui.Art.Poster(series) : e.Image, Url = local ?? Catalog.Api.EpisodeUrl(e.Id, e.Ext),
            SeriesId = series.Id, Season = e.Season, Ep = e.Num, Start = start >= 0 ? start : Store.ResumePoint(key), Local = local != null,
        };
    }

    /// <summary>Resume a Continue Watching / History entry (uses its saved URL: no lookup on the server)</summary>
    public static async void History(HistoryItem h)
    {
        if (h.Type == "live")
        {
            var ch = await Catalog.FindChannel(h.Key.Split(':')[1]);
            if (ch != null) Live(ch, null);
            return;
        }
        var local = Downloads.LocalFile(h.Key);
        Vod series = h.Type == "episode" ? await Catalog.FindVod(true, h.SeriesId) : null;
        var url = local ?? h.Url;
        if (string.IsNullOrEmpty(url) && Catalog.Api != null)
            url = h.Type == "movie" ? Catalog.Api.VodUrl(h.Key.Split(':')[1], "mp4") : null;
        if (string.IsNullOrEmpty(url)) return;
        PlayerView.Open(new PlayRequest
        {
            Item = new PlayItem
            {
                Key = h.Key, Type = h.Type, Title = h.Title, Sub = h.Sub, Image = h.Image, Url = url, SeriesId = h.SeriesId,
                Season = h.Season, Ep = h.Ep, Start = h.Finished || h.Pos < 30 ? 0 : h.Pos, Local = local != null,
            },
            Series = series,
        });
    }

    public static void Live(Channel c, List<Channel> list)
    {
        PlayerView.Open(new PlayRequest
        {
            Item = LiveItem(c),
            Channels = list,
        });
    }

    public static PlayItem LiveItem(Channel c) => new()
    {
        Key = c.Key, Type = "live", Title = c.Name, Image = c.Logo, Url = Catalog.Api.LiveUrl(c.Id), Channel = c,
    };

    public static void Download(DownloadItem d)
    {
        if (!File.Exists(d.File)) return;
        PlayerView.Open(new PlayRequest
        {
            Item = new PlayItem
            {
                Key = d.Key, Type = d.Type, Title = d.Title, Sub = d.Sub, Image = d.Image, Url = d.File, SeriesId = d.SeriesId,
                Season = d.Season, Ep = d.Ep, Start = Store.ResumePoint(d.Key), Local = true,
            },
        });
    }
}
