using System;
using System.Collections.Generic;
using System.Globalization;
using System.Xml;

namespace BrushViewer
{
    // One sensor per option. Never infer pressure from the Pressure* switch alone.
    internal enum KritaControl { Off, Pressure, Random, Unsupported, Invalid }

    internal struct KritaDynamics
    {
        internal readonly KritaControl Control;
        // Pressure minimum or jitter amount, in ABR percent.
        internal readonly double Percent;

        private KritaDynamics(KritaControl control, double percent = 0)
        {
            Control = control;
            Percent = percent;
        }

        private static bool Unit(string text, out double value)
        {
            return Double.TryParse(text, NumberStyles.Float, CultureInfo.InvariantCulture, out value)
                && value >= 0 && value <= 1;
        }

        private static bool? Switch(Dictionary<string, string> fields, string key, bool fallback)
        {
            string value;
            if (!fields.TryGetValue(key, out value)) return fallback;
            if (value == "1" || String.Equals(value, "true", StringComparison.OrdinalIgnoreCase)) return true;
            if (value == "0" || String.Equals(value, "false", StringComparison.OrdinalIgnoreCase)) return false;
            return null;
        }

        internal static KritaDynamics Read(Dictionary<string, string> fields, string option, bool pixel)
        {
            var invalid = new KritaDynamics(KritaControl.Invalid);
            var unsupported = new KritaDynamics(KritaControl.Unsupported);
            // Opacity is not checkable in Krita. Even presets without PressureOpacity
            // can have an active opacity curve. Size and rotation require their switches.
            bool? enabled = option == "Opacity"
                ? fields.ContainsKey("OpacitySensor") || fields.ContainsKey("PressureOpacity") || fields.ContainsKey("OpacityUseCurve")
                : Switch(fields, "Pressure" + option, false);
            bool? useCurve = Switch(fields, option + "UseCurve", true);
            if (enabled == false || useCurve == false) return default(KritaDynamics);
            if (enabled == null || useCurve == null) return invalid;
            if (!pixel) return unsupported;

            string text;
            double strength;
            if (fields.TryGetValue(option + "Value", out text))
            {
                if (!Unit(text, out strength)) return invalid;
                if (strength != 1) return unsupported;
            }
            if (fields.TryGetValue(option + "curveMode", out text) && text != "0") return unsupported;
            if (!fields.TryGetValue(option + "Sensor", out text) || text.Length > 4096) return invalid;
            // Accept only Krita's literal empty declaration. The XML reader still prohibits DTDs.
            const string declaration = "<!DOCTYPE params>";
            text = text.TrimStart();
            if (text.StartsWith(declaration, StringComparison.Ordinal)) text = text.Substring(declaration.Length);
            XmlElement sensor;
            try { sensor = KritaPreset.Xml(text); }
            catch (XmlException) { return invalid; }
            if (sensor.Name != "params") return invalid;
            string id = sensor.GetAttribute("id");
            bool pressure = id == "pressure";
            if (pressure && option == "Rotation") return unsupported;
            if (!pressure && (id != "fuzzy" || option == "Opacity")) return unsupported;
            if (sensor.HasAttribute("rotationModeEnabled") && sensor.GetAttribute("rotationModeEnabled") != "0")
                return unsupported;
            var curve = sensor["curve"];
            if (sensor.SelectNodes("*").Count != (curve == null ? 0 : 1) ||
                (curve != null && curve.SelectSingleNode("*") != null)) return invalid;

            bool? same = Switch(fields, option + "UseSameCurve", true);
            if (!same.HasValue) return invalid;
            if (!same.Value || !fields.TryGetValue(option + "commonCurve", out text))
            {
                if (curve != null) text = curve.InnerText;
                else if (Switch(fields, "Custom" + option, false) != true ||
                    !fields.TryGetValue("Curve" + option, out text)) return unsupported;
            }
            if (text.Length > 256) return unsupported;
            text = text.Trim();
            if (text.EndsWith(";", StringComparison.Ordinal)) text = text.Substring(0, text.Length - 1);
            var points = text.Split(';');
            if (points.Length != 2) return unsupported;
            var start = points[0].Split(',');
            var end = points[1].Split(',');
            double x0, low, x1, high;
            if (start.Length != 2 || end.Length != 2 || !Unit(start[0], out x0) || !Unit(start[1], out low)
                || !Unit(end[0], out x1) || !Unit(end[1], out high)) return invalid;
            if (x0 != 0 || x1 != 1 || high <= low) return unsupported;
            if (option == "Rotation")
            {
                // A zero-centered angular range in Krita spans a fraction of a full turn.
                if (Math.Abs(low + high - 1) > 1e-10) return unsupported;
            }
            else if (high != 1) return unsupported;
            return pressure ? new KritaDynamics(KritaControl.Pressure, low * 100)
                : new KritaDynamics(KritaControl.Random, (high - low) * 100);
        }
    }
}
