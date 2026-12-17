using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace Urrox.Ui;

/// <summary>
/// One motion system for the app: durations, easing and an interruptible frame-driven tween.
/// Respects Windows "Animation effects" (SystemParameters.ClientAreaAnimation): when off, every motion jumps to its end.
/// Transform and opacity are preferred so layout is not recomputed while animating.
/// </summary>
public static class Motion
{
    public static bool Reduced => !SystemParameters.ClientAreaAnimation;

    // Windows 11 (Fluent) motion durations: fast 167, normal 250, slow 333
    public static readonly TimeSpan Fast = TimeSpan.FromMilliseconds(167);
    public static readonly TimeSpan Base = TimeSpan.FromMilliseconds(250);
    public static readonly TimeSpan Slow = TimeSpan.FromMilliseconds(333);
    public static readonly TimeSpan Hero = TimeSpan.FromMilliseconds(700);

    /// <summary>CSS-style cubic-bezier(x1,y1,x2,y2) easing — the curve family Windows 11 uses for its motion</summary>
    public sealed class Bezier : IEasingFunction
    {
        readonly double x1, y1, x2, y2;
        public Bezier(double x1, double y1, double x2, double y2) { this.x1 = x1; this.y1 = y1; this.x2 = x2; this.y2 = y2; }
        static double At(double a, double b, double t) => 3 * a * t * (1 - t) * (1 - t) + 3 * b * t * t * (1 - t) + t * t * t;
        public double Ease(double x)
        {
            if (x <= 0) return 0; if (x >= 1) return 1;
            double t = x;
            for (var i = 0; i < 8; i++)
            {
                var cx = At(x1, x2, t) - x;
                var dx = 3 * x1 * (1 - t) * (1 - t) + 6 * (x2 - x1) * (1 - t) * t + 3 * (1 - x2) * t * t;
                if (Math.Abs(cx) < 1e-5 || Math.Abs(dx) < 1e-6) break;
                t -= cx / dx;
            }
            return At(y1, y2, Math.Clamp(t, 0, 1));
        }
    }
    /// <summary>Windows "decelerate" (fast invoke): things that respond to a click</summary>
    public static readonly IEasingFunction FastInvoke = new Bezier(0, 0, 0, 1);
    /// <summary>Windows "strong ease out": pages and flyouts arriving</summary>
    public static readonly IEasingFunction StrongOut = new Bezier(0.1, 0.9, 0.2, 1);
    /// <summary>Windows "standard": things that move from one place to another</summary>
    public static readonly IEasingFunction Standard = new Bezier(0.8, 0, 0.2, 1);

    public static readonly IEasingFunction Out = FastInvoke;
    public static readonly IEasingFunction InOut = new CubicEase { EasingMode = EasingMode.EaseInOut };
    /// <summary>Soft spring-like curve without bounce (expo out)</summary>
    public static readonly IEasingFunction Spring = StrongOut;

    /// <summary>The motion spec of the whole app (Windows 11 / Fluent): every screen takes its timings from here</summary>
    public static class Time
    {
        public static readonly TimeSpan Page = TimeSpan.FromMilliseconds(230);       // page navigation: fade + subtle slide
        public static readonly TimeSpan Back = TimeSpan.FromMilliseconds(200);       // back navigation: reverse
        public static readonly TimeSpan Hover = TimeSpan.FromMilliseconds(140);      // poster / card hover
        public static readonly TimeSpan Button = TimeSpan.FromMilliseconds(120);     // button feedback
        public static readonly TimeSpan Dialog = TimeSpan.FromMilliseconds(200);     // dialog: fade + subtle scale
        public static readonly TimeSpan Sidebar = TimeSpan.FromMilliseconds(230);    // sidebar width
        public static readonly TimeSpan Menu = TimeSpan.FromMilliseconds(150);       // menus / flyouts: fade + subtle slide
        public static readonly TimeSpan Player = TimeSpan.FromMilliseconds(340);     // player panels: coordinated resize + reveal
    }

    /// <summary>
    /// Call once at startup: honours the Windows "Animation effects" switch for every storyboard in the app
    /// (timelines run ~instantly), and lets timelines run at the display rate where WPF allows (120 Hz panels).
    /// </summary>
    public static void Init()
    {
        try
        {
            if (Reduced) Timeline.SpeedRatioProperty.OverrideMetadata(typeof(Timeline), new FrameworkPropertyMetadata(1000.0));
            Timeline.DesiredFrameRateProperty.OverrideMetadata(typeof(Timeline), new FrameworkPropertyMetadata(120));
        }
        catch { }
    }

    /// <summary>A page arrives: fade + a subtle slide up (Windows entrance transition)</summary>
    public static void PageIn(UIElement e, double dy = 24, TimeSpan? d = null) => Reveal(e, dy, 0, d ?? Time.Page);

    /// <summary>A page leaves (back navigation): fade + a subtle slide down, then done()</summary>
    public static void PageOut(UIElement e, Action done, double dy = 18, TimeSpan? d = null)
    {
        var dur = d ?? Time.Back;
        if (Reduced) { e.Opacity = 0; done?.Invoke(); return; }
        var tt = new TranslateTransform(0, 0);
        e.RenderTransform = tt;
        var fade = new DoubleAnimation(0, dur) { EasingFunction = Standard };
        fade.Completed += (_, _) => done?.Invoke();
        e.BeginAnimation(UIElement.OpacityProperty, fade);
        tt.BeginAnimation(TranslateTransform.YProperty, new DoubleAnimation(dy, dur) { EasingFunction = Standard });
    }

    static TimeSpan D(TimeSpan t) => Reduced ? TimeSpan.Zero : t;

    public static void Fade(UIElement e, double to, TimeSpan? d = null, Action done = null)
    {
        var a = new DoubleAnimation(to, D(d ?? Base)) { EasingFunction = Out };
        if (done != null) a.Completed += (_, _) => done();
        e.BeginAnimation(UIElement.OpacityProperty, a);
    }

    public static void Animate(Animatable target, DependencyProperty p, double to, TimeSpan? d = null, IEasingFunction ease = null, Action done = null)
    {
        var a = new DoubleAnimation(to, D(d ?? Base)) { EasingFunction = ease ?? Out };
        if (done != null) a.Completed += (_, _) => done();
        target.BeginAnimation(p, a, HandoffBehavior.SnapshotAndReplace);
    }

    /// <summary>Soft deceleration (expo out) — the default for things that arrive</summary>
    public static readonly IEasingFunction Decel = StrongOut;
    /// <summary>Quick press response</summary>
    public static readonly TimeSpan Press = Time.Button;

    /// <summary>
    /// Hover lift + press squeeze on the element's own RenderTransform (neighbors never move):
    /// hover scales up smoothly, pressing squeezes slightly, releasing springs back to the hover size.
    /// </summary>
    public static void HoverLift(FrameworkElement e, double scale = 1.035, double press = 0.975)
    {
        var st = new ScaleTransform(1, 1);
        e.RenderTransformOrigin = new Point(0.5, 0.5);
        e.RenderTransform = st;
        void To(double s, TimeSpan d)
        {
            Animate(st, ScaleTransform.ScaleXProperty, s, d, Decel);
            Animate(st, ScaleTransform.ScaleYProperty, s, d, Decel);
        }
        e.MouseEnter += (_, _) => To(scale, Time.Hover);
        e.MouseLeave += (_, _) => To(1, Time.Hover);
        e.PreviewMouseLeftButtonDown += (_, _) => To(press, Press);
        e.PreviewMouseLeftButtonUp += (_, _) => To(e.IsMouseOver ? scale : 1, Time.Button);
        e.LostMouseCapture += (_, _) => { if (!e.IsMouseOver) To(1, Time.Hover); };
    }

    /// <summary>Fade + small rise for something that just appeared (staggered when delay is given)</summary>
    public static void Reveal(UIElement e, double rise = 14, int delayMs = 0, TimeSpan? d = null)
    {
        if (Reduced) { e.Opacity = 1; return; }
        var tt = new TranslateTransform(0, rise);
        e.RenderTransform = tt;
        e.Opacity = 0;
        var dur = d ?? TimeSpan.FromMilliseconds(520);
        var fade = new DoubleAnimation(1, dur) { BeginTime = TimeSpan.FromMilliseconds(delayMs), EasingFunction = Out };
        var move = new DoubleAnimation(0, dur) { BeginTime = TimeSpan.FromMilliseconds(delayMs), EasingFunction = Decel };
        move.Completed += (_, _) => { if (ReferenceEquals(e.RenderTransform, tt)) e.RenderTransform = Transform.Identity; };
        e.BeginAnimation(UIElement.OpacityProperty, fade);
        tt.BeginAnimation(TranslateTransform.YProperty, move);
    }

    /// <summary>
    /// Frame-driven tween 0→1 (CompositionTarget.Rendering = display refresh rate). Returns a handle; Cancel()
    /// stops at the current value so a new tween can start from there (interruptible).
    /// </summary>
    public sealed class Tween
    {
        readonly Action<double> step;
        readonly Action done;
        readonly double ms;
        readonly IEasingFunction ease;
        DateTime start;
        bool alive;
        public double Value { get; private set; }

        public Tween(TimeSpan d, Action<double> step, Action done = null, IEasingFunction ease = null)
        {
            this.step = step; this.done = done; this.ease = ease ?? Spring;
            ms = Reduced ? 0 : d.TotalMilliseconds;
            start = DateTime.UtcNow; alive = true;
            if (ms <= 0) { Finish(); return; }
            CompositionTarget.Rendering += Tick;
        }

        void Tick(object s, EventArgs e)
        {
            if (!alive) return;
            var t = Math.Clamp((DateTime.UtcNow - start).TotalMilliseconds / ms, 0, 1);
            Value = ease.Ease(t);
            step(Value);
            if (t >= 1) Finish();
        }

        void Finish()
        {
            CompositionTarget.Rendering -= Tick;
            if (!alive) return;
            alive = false; Value = 1; step(1); done?.Invoke();
        }

        public void Cancel() { alive = false; CompositionTarget.Rendering -= Tick; }
    }

    public static double Lerp(double a, double b, double t) => a + (b - a) * t;
    public static Rect Lerp(Rect a, Rect b, double t) => new(Lerp(a.X, b.X, t), Lerp(a.Y, b.Y, t), Math.Max(0, Lerp(a.Width, b.Width, t)), Math.Max(0, Lerp(a.Height, b.Height, t)));
}
