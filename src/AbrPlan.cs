using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace BrushViewer
{
    internal sealed class AbrPlan : ConversionPlan
    {
        internal const int MaxEdge = 2500;
        internal readonly KritaBrush Brush;
        internal readonly BrushTip Tip;
        internal readonly double Diameter, Angle, Spacing;
        public override string File { get { return Brush.Source; } }
        public override BitmapSource Image
        {
            get { return Available ? BrushImages.Render(Mask(), 96, Colors.Black) : null; }
        }

        // Keep only the original. Convert one opaque gray PNG at a time, without trimming.
        internal BrushTip Mask()
        {
            return Tip.Alpha != null ? Tip : BrushPng.Convert(Tip, PngMode.Luminance, false);
        }

        internal static AbrPlan[] Create(IEnumerable<KritaBrush> brushes)
        {
            return brushes.Select(b => new AbrPlan(b)).ToArray();
        }

        private AbrPlan(KritaBrush brush)
        {
            Brush = brush;
            Name = brush.Name;
            Add("ConvertName", brush.GeneratedName ? "—" : Name, Name.Length > 4095 ? AppText.Get("AbrLongName") : Name,
                Name.Length > 4095 ? Transfer.Blocked : brush.GeneratedName ? Transfer.Unknown : Transfer.Kept);
            if (brush.Problem != null)
                Add("AbrSource", AppText.Get(brush.Problem), "—", Transfer.Unknown);
            var main = brush.Resources.Where(r => !r.Texture && !r.Mask).ToArray();
            var primary = main.FirstOrDefault();
            Tip = primary == null ? null : primary.Tip;
            string error = TipError(primary, main.Length);
            if (error != null)
            {
                Add("ConvertTip", primary == null ? "—" : primary.File ?? primary.Label, AppText.Get(error), Transfer.Blocked);
                return;
            }

            int edge = Math.Max(Tip.Width, Tip.Height);
            Add("ConvertTip", primary.File, Tip.Width + " × " + Tip.Height + " px · 8 bit", Transfer.Kept);
            string fallback = " · " + AppText.Get("SettingFallback");
            bool fixedSpacing = brush.AutoSpacing == false && brush.Interval >= 0.01 && brush.Interval <= 10;
            Spacing = fixedSpacing ? brush.Interval.Value * 100 : 25;
            Add("CompareSpacing", brush.AutoSpacing == true ? AppText.Get("AbrAutomatic") : Number(brush.Interval, " ×"),
                Number(Spacing, " %") + (fixedSpacing ? "" : fallback),
                fixedSpacing ? Transfer.Kept : brush.AutoSpacing == true ? Transfer.Approximate : Transfer.Unknown);

            double? size = edge * brush.Scale;
            bool validSize = size >= 1 && size <= MaxEdge;
            Diameter = validSize ? size.Value : edge;
            Add("AbrDiameter", Number(brush.Scale, " ×"), Number(Diameter, " px") + (validSize ? "" : fallback),
                validSize ? Transfer.Approximate : Transfer.Unknown);
            Angle = (brush.Radians.GetValueOrDefault() % (2 * Math.PI)) * 180 / Math.PI;
            if (Angle > 180) Angle -= 360;
            if (Angle < -180) Angle += 360;
            Add("AbrAngle", Number(brush.Radians, " rad"), Number(Angle, "°") + (brush.Radians.HasValue ? "" : fallback),
                !brush.Radians.HasValue ? Transfer.Unknown : Angle == 0 ? Transfer.Kept : Transfer.Approximate);

            Add("AbrEngine", String.IsNullOrEmpty(brush.Engine) ? "—" : brush.Engine, AppText.Get("ConvertPrimaryOnly"), Transfer.Omitted);
            if (brush.Pressure) Omit("AbrSensors");
            if (brush.Scatter) Omit("AbrScatter");
            if (brush.Masking) Omit("KritaMask");
            if (brush.Resources.Any(r => r.Texture)) Omit("ConvertTexture");
            Add("ConvertSkipped", AppText.Get("AbrToolOptions"), "—", Transfer.Omitted);
        }

        private static string TipError(KritaResource primary, int count)
        {
            if (primary == null) return "KritaNoTip";
            if (primary.Generated) return "KritaAuto";
            if (primary.Problem != null) return primary.Problem;
            if (primary.Tip == null) return "KritaNoTip";
            if (count > 1 || primary.File.EndsWith(".gih", StringComparison.OrdinalIgnoreCase)) return "AbrPipe";
            if (Math.Max(primary.Tip.Width, primary.Tip.Height) > MaxEdge) return "AbrTooLarge";
            return primary.MaskError;
        }

        private void Omit(string key) { Add(key, AppText.Get("SettingOn"), "—", Transfer.Omitted); }
        private static string Number(double? value, string unit)
        {
            return value.HasValue ? value.Value.ToString("0.####", CultureInfo.GetCultureInfo(AppText.English ? "en" : "de")) + unit : "—";
        }
    }
}
