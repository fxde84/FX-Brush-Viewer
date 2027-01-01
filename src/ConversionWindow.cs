using System;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Markup;
using Microsoft.Win32;

namespace BrushViewer
{
    internal sealed class ConversionWindow
    {
        private readonly Window window;
        private readonly ConversionPlan[] plans;
        private readonly ListBox rows;
        private readonly CheckBox accept;
        private readonly RadioButton single;
        private CancellationTokenSource writing;
        private readonly Action<string> status;

        internal ConversionWindow(Window owner, ConversionPlan[] plans, int initial, Action<string> status)
        {
            this.plans = plans;
            this.status = status;
            using (var stream = typeof(ConversionWindow).Assembly.GetManifestResourceStream("BrushViewer.ConversionWindow.xaml"))
                window = (Window)XamlReader.Load(stream);
            window.Owner = owner;
            window.Icon = owner.Icon;
            window.Resources.MergedDictionaries.Add(owner.Resources);
            window.SourceInitialized += delegate { AtelierTheme.UpdateNativeTitleBar(window); };
            window.MaxHeight = SystemParameters.WorkArea.Height;
            window.MaxWidth = SystemParameters.WorkArea.Width;
            rows = Get<ListBox>("Rows");
            accept = Get<CheckBox>("Accept");
            single = Get<RadioButton>("Single");
            toPhotoshop = plans is AbrPlan[];
            if (toPhotoshop)
            {
                window.Resources["ConvertTitle"] = AppText.Get("AbrTitle");
                window.Resources["ConvertScope"] = AppText.Get("AbrScope");
                window.Resources["ConvertPick"] = AppText.Get("AbrPick");
                Get<TextBlock>("SourceLabel").Text = "Krita";
                Get<TextBlock>("TargetLabel").Text = "Photoshop";
                single.Visibility = Get<RadioButton>("Bundle").Visibility = Visibility.Collapsed;
            }
            var first = plans[Math.Max(0, initial)];
            first.Include = initial >= 0 && first.Available;
            single.IsChecked = true;
            rows.ItemsSource = plans;
            var mask = Get<CheckBox>("UseMask");
            mask.Click += delegate
            {
                int index = rows.SelectedIndex;
                var original = index < 0 ? null : plans[index] as KritaPlan;
                if (original == null || !original.CanMask) return;
                plans[index] = original.WithMask(mask.IsChecked == true);
                rows.Items.Refresh();
                rows.SelectedIndex = index;
                rows.ScrollIntoView(plans[index]);
                Update();
            };
            rows.SelectionChanged += delegate
            {
                var current = rows.SelectedItem as ConversionPlan;
                var krita = current as KritaPlan;
                mask.Visibility = krita != null && krita.CanMask ? Visibility.Visible : Visibility.Collapsed;
                mask.IsChecked = krita != null && krita.Second != null;
                UpdateNotice();
                Get<ItemsControl>("Details").ItemsSource = current == null ? null : current.Fields;
                Get<ScrollViewer>("Scroll").ScrollToTop();
            };
            rows.SelectedItem = first;
            rows.ScrollIntoView(first);
            rows.AddHandler(CheckBox.ClickEvent, new RoutedEventHandler(delegate(object sender, RoutedEventArgs e)
            {
                var box = e.OriginalSource as CheckBox;
                if (box == null) return;
                var plan = (ConversionPlan)box.DataContext;
                plan.Include = box.IsChecked == true;
                rows.SelectedItem = plan;
                Update();
            }));
            Get<Button>("All").Click += delegate { SelectAll(true); };
            Get<Button>("None").Click += delegate { SelectAll(false); };
            accept.Click += delegate
            {
                var current = rows.SelectedItem as ConversionPlan;
                if (accept.IsChecked == true && (current == null || !current.Include || !current.Limited))
                {
                    var partial = plans.First(p => p.Include && p.Limited);
                    rows.SelectedItem = partial;
                    rows.ScrollIntoView(partial);
                }
                Update(false);
            };
            Get<Button>("Save").Click += async delegate { await Save(); };
            Get<Button>("Cancel").Click += delegate { window.Close(); };
            window.Closing += delegate(object sender, System.ComponentModel.CancelEventArgs e)
            {
                if (writing == null) return;
                e.Cancel = true;
                writing.Cancel();
            };
            Update();
        }

        internal void Show() { window.ShowDialog(); }
        private T Get<T>(string name) where T : class { return (T)window.FindName(name); }

        private void SelectAll(bool value)
        {
            foreach (var plan in plans) plan.Include = value && plan.Available;
            rows.Items.Refresh();
            Update();
        }

        private bool largeSelection;
        private readonly bool toPhotoshop;

        private void UpdateNotice()
        {
            var abr = rows.SelectedItem as AbrPlan;
            string notice = Get<CheckBox>("UseMask").IsChecked == true ? "ConvertMaskNotice" : "ConvertNotice";
            if (abr != null)
                notice = !abr.Available ? "AbrBlockedNotice" : abr.Computed ? "AbrShapeNotice" : "AbrNotice";
            else if (toPhotoshop) notice = "AbrNotice";
            Get<TextBlock>("Notice").Text = (largeSelection ? AppText.Get("ConvertTooBig") + " " : "") + AppText.Get(notice);
        }

        private void Update(bool changed = true)
        {
            var selected = plans.Where(p => p.Include).ToArray();
            int limited = selected.Count(p => p.Limited);
            bool large = !toPhotoshop && selected.Length == 1 && ((KritaPlan)selected[0]).EmbeddedBytes > KritaExport.MaxEmbedded;
            single.IsEnabled = selected.Length == 1 && !large;
            if (!single.IsEnabled) Get<RadioButton>("Bundle").IsChecked = true;
            largeSelection = large;
            UpdateNotice();
            Get<TextBlock>("Summary").Text = AppText.Get("ConvertSummary", selected.Length, limited, plans.Count(p => !p.Available));
            if (changed)
            {
                accept.IsChecked = false;
                var losses = Get<TextBlock>("Losses");
                var fields = selected.SelectMany(p => p.Fields).Where(f => f.Result != Transfer.Kept);
                var groups = fields.GroupBy(f => f.Result).OrderBy(g => g.Key).ToArray();
                losses.Text = String.Join(" · ", groups.Select(g => g.First().Status + " " + g.Count()));
                losses.ToolTip = String.Join(Environment.NewLine, groups.Select(g =>
                    g.First().Status + " · " + String.Join(", ", g.Select(f => f.Property).Distinct())));
                losses.Visibility = limited == 0 ? Visibility.Collapsed : Visibility.Visible;
            }
            accept.Visibility = limited == 0 ? Visibility.Collapsed : Visibility.Visible;
            Get<Button>("Save").IsEnabled = selected.Length > 0 && (limited == 0 || accept.IsChecked == true);
        }

        private async Task Save()
        {
            bool bundle = single.IsChecked != true;
            var selected = plans.Where(p => p.Include).ToArray();
            string extension = toPhotoshop ? ".abr" : bundle ? ".bundle" : ".kpp";
            var target = new SaveFileDialog {
                Title = window.Title, FileName = (selected.Length > 1 || (!toPhotoshop && bundle) ? "FX Brushes" : BrushImages.SafeName(selected[0].Name)) + extension,
                DefaultExt = extension, AddExtension = true, Filter = (toPhotoshop ? "Photoshop|*" : "Krita|*") + extension, OverwritePrompt = true
            };
            target.FileOk += delegate(object sender, System.ComponentModel.CancelEventArgs e)
            {
                if (String.Equals(Path.GetExtension(target.FileName), extension, StringComparison.OrdinalIgnoreCase)) return;
                e.Cancel = true;
                MessageBox.Show(window, AppText.Get("ChooseExtension", extension), Program.AppName);
            };
            if (target.ShowDialog(window) != true) return;
            string path = target.FileName;
            bool overwrite = File.Exists(path);
            writing = new CancellationTokenSource();
            Get<DockPanel>("Options").IsEnabled = accept.IsEnabled = Get<Button>("Save").IsEnabled = false;
            var summary = Get<TextBlock>("Summary");
            summary.Text = toPhotoshop ? AppText.Get("AbrWorking", 0, selected.Length) : AppText.Get("ConvertWorking");
            try
            {
                if (toPhotoshop)
                {
                    var progress = new Progress<int>(n => summary.Text = AppText.Get("AbrWorking", n, selected.Length));
                    await Task.Run(() => AbrExport.Save(selected.Cast<AbrPlan>().ToArray(), path, overwrite, writing.Token, progress));
                }
                else
                    await Task.Run(() => KritaExport.Save(selected.Cast<KritaPlan>().ToArray(), path, bundle, overwrite, writing.Token));
                string done = AppText.Get("ConvertDone", selected.Length, selected.Count(p => p.Limited));
                status(done + " · " + path);
                MessageBox.Show(window, done + Environment.NewLine + path, Program.AppName);
            }
            catch (OperationCanceledException) { status(AppText.Get("OperationCanceled")); }
            catch (Exception ex)
            {
                MessageBox.Show(window, ex.Message, Program.AppName, MessageBoxButton.OK, MessageBoxImage.Warning);
                return;
            }
            finally
            {
                writing.Dispose();
                writing = null;
                Get<DockPanel>("Options").IsEnabled = accept.IsEnabled = true;
                Update(false);
            }
            window.Close();
        }
    }
}
