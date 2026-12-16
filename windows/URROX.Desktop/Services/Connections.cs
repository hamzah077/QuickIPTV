namespace Urrox.Services;

/// <summary>
/// One place that decides who may use the IPTV connection: playback (VOD or live) and downloads.
/// Most subscriptions allow one connection; opening a second stream gets the account blocked.
///  - Playback acquires the connection before any URL is opened and releases it when the stream is closed.
///  - While playback holds it, downloads wait (they resume from the same byte afterwards) unless the
///    subscription clearly allows more connections AND the user turned the protection off.
///  - Nothing is ever pre-opened (no prewarming, no previews).
/// </summary>
public static class Connections
{
    static int playing;
    public static bool Playing => playing > 0;

    public static int MaxConnections
    {
        get
        {
            var a = Store.Current;
            return a != null && Store.Data.AccInfo.TryGetValue(a.Id, out var i) && i.MaxCons > 0 ? i.MaxCons : 1;
        }
    }

    public static void BeginPlayback(bool localFile)
    {
        playing++;
        if (localFile) return;
        if (Store.Data.PauseDownloadsWhilePlaying || MaxConnections <= 1) Downloads.Hold();
    }

    public static void EndPlayback()
    {
        if (playing > 0) playing--;
        if (playing == 0 && Downloads.Held) Downloads.Release();
    }
}
