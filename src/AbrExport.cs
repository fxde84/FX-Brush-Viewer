using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Threading;

namespace BrushViewer
{
    // ABR 6.2: only sampled presets reference the uncompressed 8-bit masks.
    internal sealed class AbrExport
    {
        private readonly Stream output;

        private AbrExport(Stream output) { this.output = output; }

        internal static void Save(AbrPlan[] plans, string path, bool overwrite, CancellationToken token, IProgress<int> progress)
        {
            token.ThrowIfCancellationRequested();
            if (plans.Length == 0 || plans.Any(p => !p.Available) ||
                !String.Equals(Path.GetExtension(path), ".abr", StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException(AppText.Get("ConvertBlocked"));
            if (plans.Length > BrushPack.MaxTips) throw Limit();
            foreach (var group in plans.GroupBy(p => p.Brush.SourcePath, StringComparer.OrdinalIgnoreCase))
            {
                token.ThrowIfCancellationRequested();
                using (var file = File.OpenRead(group.Key))
                {
                    string hash = BrushFiles.Fingerprint(file, token);
                    if (group.Any(p => p.Brush.Fingerprint != hash))
                        throw new IOException(AppText.Get("ConvertReload", Path.GetFileName(group.Key)));
                }
            }

            BrushImages.SaveOutput(path, overwrite, stream =>
            {
                new AbrExport(stream).Write(plans, token, progress);
                token.ThrowIfCancellationRequested();
            });
        }

        private static InvalidDataException Limit() { return new InvalidDataException(AppText.Get("AbrOutputLimit")); }

        private void Write(AbrPlan[] plans, CancellationToken token, IProgress<int> progress)
        {
            Short(6);
            Short(2);
            var ids = new string[plans.Length];
            var samples = new HashSet<string>(StringComparer.Ordinal);
            long start = Begin("samp");
            using (var sha = SHA256.Create())
            {
                for (int i = 0; i < plans.Length; i++)
                {
                    token.ThrowIfCancellationRequested();
                    if (!plans[i].Computed)
                    {
                        var mask = plans[i].Mask();
                        string id = SampleId(mask, sha);
                        if (samples.Add(id)) WriteSample(mask, id, token);
                        ids[i] = id;
                    }
                    if (progress != null && (i % 16 == 0 || i + 1 == plans.Length)) progress.Report(i + 1);
                }
            }
            End(start);

            start = Begin("desc");
            Int(16);
            Descriptor("null", 1);
            Key("Brsh");
            Ascii("VlLs");
            Int(plans.Length);
            for (int i = 0; i < plans.Length; i++)
            {
                token.ThrowIfCancellationRequested();
                WritePreset(plans[i], ids[i]);
                if (output.Position > BrushPack.MaxBytes) throw Limit();
            }
            End(start);
        }

        // A stable link keeps descriptor fingerprints intact on repeat exports.
        private static string SampleId(BrushTip mask, SHA256 sha)
        {
            byte[] size = { (byte)(mask.Width >> 8), (byte)mask.Width, (byte)(mask.Height >> 8), (byte)mask.Height };
            sha.Initialize();
            sha.TransformBlock(size, 0, size.Length, size, 0);
            sha.TransformBlock(mask.Alpha, 0, mask.Alpha.Length, null, 0);
            sha.TransformFinalBlock(size, 0, 0);
            byte[] id = new byte[16];
            Array.Copy(sha.Hash, id, id.Length);
            return new Guid(id).ToString("D");
        }

        private void WriteSample(BrushTip mask, string id, CancellationToken token)
        {
            byte[] alpha = mask.Alpha;
            int size = 1 + id.Length + 264 + 19 + alpha.Length + 8;
            if (output.Position + 4 + size + Padding(size) > BrushPack.MaxBytes) throw Limit();
            Int(size);
            output.WriteByte((byte)id.Length);
            Ascii(id);

            // Virtual memory array list v3. Bounds occur in both list and channel.
            Short(1);
            Short(0);
            Int(3);
            Int(alpha.Length + 279);
            Bounds(mask);
            Int(56);
            for (int i = 0; i < 55; i++) Int(0);
            Int(1);
            Int(alpha.Length + 23);
            Int(8);
            Bounds(mask);
            Short(8);
            output.WriteByte(0);
            for (int pos = 0; pos < alpha.Length; pos += 65536)
            {
                token.ThrowIfCancellationRequested();
                output.Write(alpha, pos, Math.Min(65536, alpha.Length - pos));
            }
            Int(0);
            Int(0);
            Pad(size);
        }

        private void Bounds(BrushTip tip)
        {
            Int(0);
            Int(0);
            Int(tip.Height);
            Int(tip.Width);
        }

        private void WritePreset(AbrPlan plan, string id)
        {
            Ascii("Objc");
            var brush = plan.Brush;
            bool sizePressure = brush.Size.Control == KritaControl.Pressure;
            bool sizeRandom = brush.Size.Control == KritaControl.Random;
            bool angleRandom = brush.Rotation.Control == KritaControl.Random;
            bool shape = sizePressure || sizeRandom || angleRandom;
            bool opacity = brush.Opacity.Control == KritaControl.Pressure;
            Descriptor("brushPreset", 3 + (shape ? 4 : 0) + (opacity ? 2 : 0));
            Text("Nm  ", plan.Name);
            Measure("Spcn", "#Prc", plan.Spacing);
            Key("Brsh");
            Ascii("Objc");
            if (plan.Computed)
            {
                Descriptor("computedBrush", 8);
                Measure("Hrdn", "#Prc", plan.Hardness);
                Flag("flipX", false);
                Flag("flipY", false);
            }
            else
            {
                Descriptor("sampledBrush", 7);
                Text("Nm  ", plan.Name);
                Text("sampledData", id);
            }
            Measure("Dmtr", "#Pxl", plan.Diameter);
            Measure("Angl", "#Ang", plan.Angle);
            Measure("Rndn", "#Prc", plan.Roundness);
            Measure("Spcn", "#Prc", plan.Spacing);
            Flag("Intr", true);

            // Dynamics belong to the preset, never to the shared mask or the tip descriptor.
            if (shape)
            {
                Flag("useTipDynamics", true);
                Measure("minimumDiameter", "#Prc", sizePressure ? brush.Size.Percent : 0);
                Variation("szVr", sizePressure, sizeRandom ? brush.Size.Percent : 0, 0);
                Variation("angleDynamics", false, angleRandom ? brush.Rotation.Percent : 0, 0);
            }
            if (opacity)
            {
                Flag("usePaintDynamics", true);
                Variation("opVr", true, 0, brush.Opacity.Percent);
            }
        }

        private void Variation(string key, bool pressure, double jitter, double minimum)
        {
            Key(key);
            Ascii("Objc");
            Descriptor("brVr", 4);
            Key("bVTy");
            Ascii("long");
            Int(pressure ? 2 : 0);
            Key("fStp");
            Ascii("long");
            Int(25); // Inactive fade steps, as in the reference presets.
            Measure("jitter", "#Prc", jitter);
            Measure("Mnm ", "#Prc", minimum);
        }

        private void Flag(string key, bool value)
        {
            Key(key);
            Ascii("bool");
            output.WriteByte((byte)(value ? 1 : 0));
        }

        private long Begin(string name)
        {
            Ascii("8BIM" + name);
            Int(0);
            return output.Position;
        }

        private void End(long start)
        {
            int length = checked((int)(output.Position - start));
            output.Position = start - 4;
            Int(length);
            output.Position = start + length;
            Pad(length);
            if (output.Position > BrushPack.MaxBytes) throw Limit();
        }

        private static int Padding(int length) { return (4 - length % 4) % 4; }
        private void Pad(int length) { for (int i = Padding(length); i > 0; i--) output.WriteByte(0); }
        private void Short(int n) { output.WriteByte((byte)(n >> 8)); output.WriteByte((byte)n); }
        private void Int(int n) { Short(n >> 16); Short(n); }
        private void Ascii(string text) { output.Write(Encoding.ASCII.GetBytes(text), 0, text.Length); }
        private void Key(string key) { Int(key.Length == 4 ? 0 : key.Length); Ascii(key); }
        private void Descriptor(string type, int fields) { Int(0); Key(type); Int(fields); }

        private void Text(string key, string value)
        {
            Key(key);
            Ascii("TEXT");
            Int(value.Length + 1);
            var bytes = Encoding.BigEndianUnicode.GetBytes(value);
            output.Write(bytes, 0, bytes.Length);
            Short(0);
        }

        private void Measure(string key, string unit, double value)
        {
            Key(key);
            Ascii("UntF" + unit);
            byte[] bytes = BitConverter.GetBytes(value);
            if (BitConverter.IsLittleEndian) Array.Reverse(bytes);
            output.Write(bytes, 0, bytes.Length);
        }
    }
}
