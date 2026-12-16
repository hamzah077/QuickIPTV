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

    public static readonly TimeSpan Fast = TimeSpan.FromMilliseconds(160);
    public static readonly TimeSpan Base = TimeSpan.FromMilliseconds(280);
    public static readonly TimeSpan Slow = TimeSpan.FromMilliseconds(460);
    public static readonly TimeSpan Hero = TimeSpan.FromMilliseconds(700);

    public static readonly IEasingFunction Out = new CubicEase { EasingMode = EasingMode.EaseOut };
    public static readonly IEasingFunction InOut = new CubicEase { EasingMode = EasingMode.EaseInOut };
    /// <summary>Soft spring-like curve without bounce (expo out)</summary>
    public static readonly IEasingFunction Spring = new ExponentialEase { EasingMode = EasingMode.EaseOut, Exponent = 5 };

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
    public static readonly IEasingFunction Decel = new ExponentialEase { EasingMode = EasingMode.EaseOut, Exponent = 6 };
    /// <summary>Quick press response</summary>
    public static readonly TimeSpan Press = TimeSpan.FromMilliseconds(90);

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
        e.MouseEnter += (_, _) => To(scale, TimeSpan.FromMilliseconds(220));
        e.MouseLeave += (_, _) => To(1, TimeSpan.FromMilliseconds(260));
        e.PreviewMouseLeftButtonDown += (_, _) => To(press, Press);
        e.PreviewMouseLeftButtonUp += (_, _) => To(e.IsMouseOver ? scale : 1, TimeSpan.FromMilliseconds(260));
        e.LostMouseCapture += (_, _) => { if (!e.IsMouseOver) To(1, TimeSpan.FromMilliseconds(260)); };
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
