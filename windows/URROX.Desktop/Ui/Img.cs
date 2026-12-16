using System.IO;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;
using Urrox.Services;

namespace Urrox.Ui;

/// <summary>تحميل الصور: كاش بالقرص + فك الصورة بخيط ثاني بالحجم المطلوب (عشان التمرير يكون ناعم)</summary>
public static class Img
{
    static readonly HttpClient http = new() { Timeout = TimeSpan.FromSeconds(15) };
    static readonly string dir = Path.Combine(Store.Dir, "img");
    static readonly SemaphoreSlim gate = new(8);
    static readonly Dictionary<string, WeakReference<BitmapSource>> mem = new();

    static Img()
    {
        Directory.CreateDirectory(dir);
        http.DefaultRequestHeaders.UserAgent.ParseAdd("URROX/1.0 (Windows)");
    }

    static string FileOf(string url)
    {
        var h = Convert.ToHexString(SHA1.HashData(Encoding.UTF8.GetBytes(url)));
        return Path.Combine(dir, h);
    }

    public static async Task<BitmapSource> Get(string url, int width)
    {
        if (string.IsNullOrWhiteSpace(url) || !url.StartsWith("http")) return null;
        var mk = url + "#" + width;
        lock (mem) if (mem.TryGetValue(mk, out var w) && w.TryGetTarget(out var b)) return b;
        await gate.WaitAsync();
        try
        {
            return await Task.Run(async () =>
            {
                var f = FileOf(url);
                byte[] data = null;
                try { if (File.Exists(f)) data = await File.ReadAllBytesAsync(f); } catch { }
                if (data == null)
                {
                    try
                    {
                        data = await http.GetByteArrayAsync(url);
                        try { await File.WriteAllBytesAsync(f, data); } catch { }
                    }
                    catch { return null; }
                }
                try
                {
                    var bi = new BitmapImage();
                    bi.BeginInit();
                    bi.CacheOption = BitmapCacheOption.OnLoad;
                    bi.CreateOptions = BitmapCreateOptions.IgnoreColorProfile;
                    if (width > 0) bi.DecodePixelWidth = width;
                    bi.StreamSource = new MemoryStream(data);
                    bi.EndInit();
                    bi.Freeze();
                    lock (mem) mem[mk] = new WeakReference<BitmapSource>(bi);
                    return (BitmapSource)bi;
                }
                catch { return null; }
            });
        }
        finally { gate.Release(); }
    }

    /// <summary>يحط الصورة بالعنصر لو ما تغير (القوائم تعيد استخدام العناصر)</summary>
    public static async void Set(Image img, string url, int width, bool fade = true)
    {
        img.Tag = url;
        if (string.IsNullOrEmpty(url)) { img.Source = null; return; }
        var mk = url + "#" + width;
        BitmapSource quick = null;
        lock (mem) if (mem.TryGetValue(mk, out var w)) w.TryGetTarget(out quick);
        if (quick != null) { img.Source = quick; img.Opacity = 1; return; }
        img.Source = null;
        var b = await Get(url, width);
        if (!Equals(img.Tag, url) || b == null) return;
        img.Source = b;
        if (fade) { img.Opacity = 0; img.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(1, TimeSpan.FromMilliseconds(180))); }
    }

    /// <summary>Bounded disk cache: above ~600 MB the oldest files are removed (runs in the background at startup)</summary>
    public static void Trim() => Task.Run(() =>
    {
        try
        {
            var files = new DirectoryInfo(dir).GetFiles().OrderBy(f => f.LastAccessTimeUtc).ToList();
            long total = files.Sum(f => f.Length), max = 600L << 20;
            foreach (var f in files) { if (total <= max) break; total -= f.Length; try { f.Delete(); } catch { } }
        }
        catch { }
    });

    public static Image New(Stretch s = Stretch.UniformToFill)
    {
        var i = new Image { Stretch = s, FlowDirection = FlowDirection.LeftToRight };
        RenderOptions.SetBitmapScalingMode(i, BitmapScalingMode.HighQuality);
        return i;
    }
}
