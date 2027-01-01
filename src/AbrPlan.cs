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
        internal readonly bool Computed;
        internal readonly double Diameter, Angle, Spacing, Roundness, Hardness;
        public override string File { get { return Brush.Source; } }
        public override BitmapSource Image
        {
            get
            {
                if (!Available) return null;
                return Computed ? AbrBrush.SimulateShape(Angle, Roundness, Hardness, 95)
                    : BrushImages.Render(Mask(), 96, Colors.Black);
            }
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
            Computed = primary != null && primary.Generated;
            string error = Computed ? ShapeError(brush, primary.AutoTip, main.Length) : TipError(primary, main.Length);
            if (error != null)
            {
                Add("ConvertTip", primary == null ? "—" : primary.File ?? primary.Label, AppText.Get(error), Transfer.Blocked);
                return;
            }

            string fallback = " · " + AppText.Get("SettingFallback");
            Roundness = 100;
            if (Computed)
            {
                var shape = primary.AutoTip;
                Diameter = shape.Diameter.Value;
                Roundness = shape.Ratio.Value * 100;
                // Invert the nominal value used by KritaExport. Edge profiles differ.
                Hardness = shape.HorizontalFade.Value * 100;
                string form = AppText.Get(Roundness == 100 ? "AbrCircle" : "AbrEllipse");
                Add("ConvertTip", form, form, Transfer.Kept);
                Add("AbrDiameter", Number(Diameter, " px"), Number(Diameter, " px"), Transfer.Kept);
                Add("AbrRoundness", Number(shape.Ratio, ""), Number(Roundness, " %"), Transfer.Kept);
                Add("AbrHardness", AppText.Get("ConvertFade", Number(shape.HorizontalFade, "")),
                    Number(Hardness, " %"), Transfer.Approximate);
            }
            else
            {
                int edge = Math.Max(Tip.Width, Tip.Height);
                Add("ConvertTip", primary.File, Tip.Width + " × " + Tip.Height + " px · 8 bit", Transfer.Kept);
                double? size = edge * brush.Scale;
                bool validSize = size >= 1 && size <= MaxEdge;
                Diameter = validSize ? size.Value : edge;
                Add("AbrDiameter", Number(brush.Scale, " ×"), Number(Diameter, " px") + (validSize ? "" : fallback),
                    validSize ? Transfer.Approximate : Transfer.Unknown);
            }

            bool fixedSpacing = brush.AutoSpacing == false && brush.Interval >= 0.01 && brush.Interval <= 10;
            Spacing = fixedSpacing ? brush.Interval.Value * 100 : 25;
            Add("CompareSpacing", brush.AutoSpacing == true ? AppText.Get("AbrAutomatic") : Number(brush.Interval, " ×"),
                Number(Spacing, " %") + (fixedSpacing ? "" : fallback),
                fixedSpacing ? Transfer.Kept : brush.AutoSpacing == true ? Transfer.Approximate : Transfer.Unknown);

            Angle = (brush.Radians.GetValueOrDefault() % (2 * Math.PI)) * 180 / Math.PI;
            if (Angle > 180) Angle -= 360;
            if (Angle < -180) Angle += 360;
            Add("AbrAngle", Number(brush.Radians, " rad"), Number(Angle, "°") + (brush.Radians.HasValue ? "" : fallback),
                !brush.Radians.HasValue ? Transfer.Unknown : Angle == 0 ? Transfer.Kept : Transfer.Approximate);

            if (Computed)
            {
                bool? aa = primary.AutoTip.Antialias;
                Add("AbrAntialias", aa.HasValue ? AppText.Get(aa.Value ? "SettingOn" : "SettingOff") : "—",
                    "—", aa.HasValue ? Transfer.Omitted : Transfer.Unknown);
            }
            Add("AbrEngine", String.IsNullOrEmpty(brush.Engine) ? "—" : brush.Engine, "—", Transfer.Omitted);
            Dynamics(brush.Size, "AbrSizeSensor", "AbrSizePressure", "AbrSizeJitter");
            Dynamics(brush.Opacity, "AbrOpacitySensor", "AbrOpacityPressure", null);
            Dynamics(brush.Rotation, "AbrRotationSensor", null, "AbrAngleJitter");
            if (brush.Flow) Omit("AbrFlowSensor");
            if (brush.Scatter) Omit("AbrScatter");
            if (brush.Masking) Omit("KritaMask");
            if (brush.Resources.Any(r => r.Texture)) Omit("ConvertTexture");
            Add("ConvertSkipped", AppText.Get("AbrToolOptions"), "—", Transfer.Omitted);
        }

        private void Dynamics(KritaDynamics option, string label, string pressure, string random)
        {
            switch (option.Control)
            {
                case KritaControl.Pressure:
                    string minimum = AppText.Get("AbrMinimum", Number(option.Percent, " %"));
                    Add(pressure, AppText.Get("ConvertLinear") + Environment.NewLine + minimum, minimum, Transfer.Approximate);
                    break;
                case KritaControl.Random:
                    string amount = Number(option.Percent, " %");
                    Add(random, AppText.Get("ConvertRandom") + Environment.NewLine + amount, amount, Transfer.Approximate);
                    break;
                case KritaControl.Unsupported:
                    Add(label, AppText.Get("AbrUnsupportedSensor"), "—", Transfer.Omitted);
                    break;
                case KritaControl.Invalid:
                    Add(label, AppText.Get("AbrInvalidSensor"), "—", Transfer.Unknown);
                    break;
            }
        }

        private static string ShapeError(KritaBrush brush, KritaAutoTip shape, int count)
        {
            if (brush.Engine != "paintbrush") return "AbrPixelOnly";
            if (count != 1 || shape == null || !brush.Radians.HasValue) return "ConvertInvalidShape";
            if (!shape.StandardCircle || shape.Spikes != 2) return "AbrStandardOnly";
            if (shape.Density != 1 || shape.Randomness != 0) return "AbrUniformOnly";
            if (shape.Diameter > MaxEdge) return "AbrTooLarge";
            if (!(shape.Diameter >= 1 && shape.Ratio >= 0.01 && shape.Ratio <= 1 &&
                  shape.HorizontalFade >= 0 && shape.HorizontalFade <= 1 && shape.VerticalFade >= 0 && shape.VerticalFade <= 1))
                return "ConvertInvalidShape";
            if (shape.HorizontalFade != shape.VerticalFade) return "AbrUnequalFade";
            return null;
        }

        private static string TipError(KritaResource primary, int count)
        {
            if (primary == null) return "KritaNoTip";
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
